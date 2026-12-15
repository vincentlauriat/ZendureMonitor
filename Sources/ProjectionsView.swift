import Charts
import SwiftUI
import ZendureCore

/// Rubrique « Projections » : les prochaines heures, et ce qu'elles
/// deviendraient sous d'autres hypothèses.
///
/// - Scénario : météo, consommation, appareil ajouté, réglages de batterie et
///   horizon, recalculés en direct. Simulation seulement : rien n'est envoyé
///   à l'appareil.
/// - En résumé : autosuffisance, solaire utilisé, réseau, soleil en trop,
///   avec l'écart à la situation actuelle.
/// - Flux : d'où vient l'énergie de la maison, où part le soleil en trop.
/// - Stockage : ce que le bilan fait de la batterie, dit en heures.
///
/// Les entrées lourdes (courbes solaires, profil, calibration) sont calculées
/// une fois par minute ; un réglage du scénario ne relance que la simulation.
struct ProjectionsView: View {
    @EnvironmentObject private var monitor: Monitor
    @StateObject private var weather = WeatherService()
    @AppStorage("sunLatitude") private var latitude: Double = 0
    @AppStorage("sunLongitude") private var longitude: Double = 0
    @State private var recentDays: [DayCurves] = []
    @State private var inputs: Inputs?
    @State private var settings = ScenarioSettings()
    @State private var result: Outcome.Pair?
    @State private var hover = HoverState()

    /// Jours de mesure pris pour le profil de consommation et la calibration.
    private static let recentDayCount = 7

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let inputs {
                    scenarioCard(inputs)
                    if let result {
                        summaryCard(result)
                        flowsCard(result, inputs: inputs)
                        storageCard(result, inputs: inputs)
                    } else {
                        gapCard(inputs)
                    }
                    methodNote
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: "\(latitude),\(longitude)") {
            weather.refresh(latitude: latitude, longitude: longitude)
        }
        .task(id: monitor.todayCurves.day) {
            recentDays = await monitor.loadRecentCurves(before: monitor.todayCurves.day, count: Self.recentDayCount)
            refreshInputs()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                refreshInputs()
            }
        }
        .onChange(of: weather.weather) { refreshInputs() }
        .onChange(of: settings.horizonHours) { refreshInputs() }
        .onChange(of: settings) { recompute() }
        // Niveau, réserve ou plafond arrivés ou changés : pas besoin d'attendre la minute.
        .onChange(of: batteryKey) { refreshInputs() }
    }

    // MARK: - Entrées

    private var batteryKey: String {
        let state = monitor.state
        return "\(state?.electricLevel ?? -1)|\(state?.socMin ?? -1)|\(state?.socMax ?? -1)|\(state?.outputLimit ?? -1)"
    }

    /// Ce qui ne dépend pas du scénario, hors horizon.
    struct Inputs {
        let start: Date
        let horizonHours: Int
        let hasSite: Bool
        let hasPanelArrays: Bool
        let weatherError: String?
        /// Courbes solaires par ciel, au quart d'heure depuis `start`.
        let solar: [ScenarioSettings.Sky: [SolarForecast.Point]]
        let loadProfile: [Double?]
        /// Talon et consommation journalière mesurés, tirés du profil.
        let loadShape: EnergyForecast.LoadShape?
        let hasConsumption: Bool
        let calibration: EnergyForecast.Calibration?
        let calibrated: Bool
        /// Valeurs actuelles de la batterie, nil si l'appareil ne les a pas encore données.
        let current: CurrentBattery?

        var end: Date { start.addingTimeInterval(TimeInterval(horizonHours) * 3600) }
    }

    /// Valeurs actuelles de la batterie. Seul le niveau est indispensable :
    /// une réserve ou un plafond que l'appareil ne donne pas (`minSoc`,
    /// `socSet` absents) prend une valeur supposée, signalée et réglable.
    struct CurrentBattery: Equatable {
        static let assumedFloor = 10.0
        static let assumedCeiling = 100.0

        let level: Double
        let knownFloor: Double?
        let knownCeiling: Double?
        /// Nil quand l'appareil ne la donne pas ou qu'elle vaut 0 (mode piloté).
        let outputLimit: Double?

        var floor: Double { knownFloor ?? Self.assumedFloor }
        var ceiling: Double { knownCeiling ?? Self.assumedCeiling }
    }

    private func refreshInputs() {
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let hours = settings.horizonHours
        let arrays = PanelArrayStore.load()
        let hasSite = latitude != 0 || longitude != 0
        var solar: [ScenarioSettings.Sky: [SolarForecast.Point]] = [:]
        if hasSite, !arrays.isEmpty {
            // Ciels de référence : une nébulosité constante sur tout l'horizon.
            let firstHour = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
            func constant(_ percent: Double) -> [SolarForecast.CloudCover] {
                (0...hours).map { .init(hourStart: firstHour.addingTimeInterval(Double($0) * 3600), percent: percent) }
            }
            for sky in ScenarioSettings.Sky.allCases {
                let cover: [SolarForecast.CloudCover] = switch sky {
                case .forecast: weather.weather?.hourlyCloud ?? []
                case .clear: constant(0)
                case .overcast: constant(100)
                }
                solar[sky] = SolarForecast.curve(arrays: arrays, latitude: latitude, longitude: longitude,
                                                 from: start, hours: Double(hours), cloudCover: cover)
            }
        }
        let loadProfile = EnergyForecast.loadProfile(recentDays)
        let learnt = EnergyForecast.calibrate(recentDays + [monitor.todayCurves])
        let state = monitor.state
        var current: CurrentBattery?
        if let level = state?.electricLevel {
            current = CurrentBattery(level: level, knownFloor: state?.socMin, knownCeiling: state?.socMax,
                                     outputLimit: state?.outputLimit.flatMap { $0 > 0 ? $0 : nil })
        }
        inputs = Inputs(
            start: start, horizonHours: hours, hasSite: hasSite, hasPanelArrays: !arrays.isEmpty,
            weatherError: weather.lastError, solar: solar, loadProfile: loadProfile,
            loadShape: EnergyForecast.loadShape(loadProfile),
            hasConsumption: loadProfile.contains { $0 != nil },
            calibration: learnt ?? state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:)),
            calibrated: learnt != nil, current: current)
        if settings.applianceStartHours > Double(hours - 1) {
            settings.applianceStartHours = Double(hours - 1)
        }
        recompute()
    }

    private func recompute() {
        guard let inputs else { result = nil; return }
        result = Outcome.pair(inputs: inputs, settings: settings)
    }

    // MARK: - Scénario

    private func scenarioCard(_ inputs: Inputs) -> some View {
        MetricCard(title: "Scénario", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Picker("Horizon", selection: $settings.horizonHours) {
                        Text("24 h").tag(24)
                        Text("48 h").tag(48)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Label("Simulation : rien n'est envoyé à la batterie", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        settings.reset()
                    } label: {
                        Label("Revenir à la situation actuelle", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!settings.isModified)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 10) {
                    GridRow {
                        sunControls
                        loadControls(inputs)
                        batteryControls(inputs)
                    }
                }
            }
        }
    }

    private var sunControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            groupTitle("Soleil", systemImage: "sun.max")
            Picker("Ciel", selection: $settings.sky) {
                ForEach(ScenarioSettings.Sky.allCases, id: \.self) { sky in
                    Text(sky.label).tag(sky)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            slider("Production", value: $settings.solarPercent, in: 25...150, step: 5,
                   text: "\(Int(settings.solarPercent)) %", isDefault: settings.solarPercent == 100)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadControls(_ inputs: Inputs) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            groupTitle("Consommation", systemImage: "house")
            if let shape = inputs.loadShape {
                consumptionTargetControls(shape)
            }
            Picker("Appareil ajouté", selection: $settings.appliance) {
                ForEach(ScenarioSettings.Appliance.allCases, id: \.self) { appliance in
                    Text(appliance.label).tag(appliance)
                }
            }
            .onChange(of: settings.appliance) { _, appliance in
                if let preset = appliance.preset {
                    settings.applianceWatts = preset.watts
                    settings.applianceHours = preset.hours
                }
            }
            if settings.appliance != .none {
                slider("Puissance", value: $settings.applianceWatts, in: 300...7400, step: 100,
                       text: Format.watts(settings.applianceWatts), isDefault: false)
                slider("Durée", value: $settings.applianceHours, in: 0.25...8, step: 0.25,
                       text: Self.duration(settings.applianceHours * 3600), isDefault: false)
                slider("Démarrage", value: $settings.applianceStartHours,
                       in: 0...Double(inputs.horizonHours - 1), step: 0.25,
                       text: Self.clock(inputs.start.addingTimeInterval(settings.applianceStartHours * 3600),
                                        from: inputs.start),
                       isDefault: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Consommation cible (kWh par jour) et talon (W), partis des valeurs
    /// mesurées. Au-dessus du talon, la forme des journées mesurées est
    /// conservée et mise à l'échelle pour atteindre la cible.
    @ViewBuilder
    private func consumptionTargetControls(_ shape: EnergyForecast.LoadShape) -> some View {
        let measuredKWh = shape.dailyWh / 1000
        let target = settings.targetDailyKWh ?? measuredKWh
        let baseload = settings.baseloadWatts ?? shape.baseloadWatts
        let targetRange = 1...max(40, (measuredKWh * 2).rounded(.up))
        let baseloadRange = 0...max(1500, (shape.baseloadWatts * 3 / 50).rounded(.up) * 50)
        slider("Consommation cible", value: Binding(get: { target }, set: { settings.targetDailyKWh = $0 }),
               in: targetRange, step: 0.5,
               text: settings.targetDailyKWh == nil
                   ? String(localized: "\(Self.kWh(target)) /jour (mesurée)")
                   : String(localized: "\(Self.kWh(target)) /jour"),
               isDefault: settings.targetDailyKWh == nil)
        slider("Talon", value: Binding(get: { baseload }, set: { settings.baseloadWatts = $0 }),
               in: baseloadRange, step: 10,
               text: settings.baseloadWatts == nil
                   ? String(localized: "\(Format.watts(baseload)) (mesuré)")
                   : Format.watts(baseload),
               isDefault: settings.baseloadWatts == nil)
        if target * 1000 < baseload * 24 {
            Text("La cible est sous le talon sur 24 h (\(Self.kWh(baseload * 24 / 1000))) : la maison reste au talon.")
                .font(.caption2).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Talon : ce que la maison consomme en continu (veilles, réfrigérateur, VMC). Au-dessus, la forme de vos journées est conservée.")
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// « 26,2 kWh ».
    static func kWh(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) kWh"
    }

    private func batteryControls(_ inputs: Inputs) -> some View {
        let current = inputs.current
        let level = settings.level ?? current?.level ?? 50
        let floor = settings.floor ?? current?.floor ?? 10
        let ceiling = settings.ceiling ?? current?.ceiling ?? 100
        let limit = settings.outputLimit ?? current?.outputLimit ?? ScenarioSettings.unlimitedOutput
        return VStack(alignment: .leading, spacing: 10) {
            groupTitle("Batterie", systemImage: "battery.75percent")
            slider("Niveau de départ", value: batteryBinding(\.level, current: level), in: 0...100, step: 1,
                   text: "\(Int(level.rounded())) %", isDefault: settings.level == nil)
            slider("Réserve", value: batteryBinding(\.floor, current: floor), in: 0...60, step: 1,
                   text: Self.percent(floor, assumed: settings.floor == nil && current?.knownFloor == nil),
                   isDefault: settings.floor == nil)
            slider("Plafond", value: batteryBinding(\.ceiling, current: ceiling), in: 60...100, step: 1,
                   text: Self.percent(ceiling, assumed: settings.ceiling == nil && current?.knownCeiling == nil),
                   isDefault: settings.ceiling == nil)
            slider("Limite de sortie", value: batteryBinding(\.outputLimit, current: limit),
                   in: 100...ScenarioSettings.unlimitedOutput, step: 50,
                   text: limit >= ScenarioSettings.unlimitedOutput
                       ? String(localized: "sans limite") : Format.watts(limit),
                   isDefault: settings.outputLimit == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// « 10 % », « 10 % (supposé) » quand l'appareil ne donne pas la valeur.
    static func percent(_ value: Double, assumed: Bool) -> String {
        let text = "\(Int(value.rounded())) %"
        return assumed ? String(localized: "\(text) (supposé)") : text
    }

    /// Curseur d'un réglage de batterie : il part de la valeur actuelle et ne
    /// devient une hypothèse qu'une fois bougé.
    private func batteryBinding(_ keyPath: WritableKeyPath<ScenarioSettings, Double?>,
                                current: Double) -> Binding<Double> {
        Binding(get: { settings[keyPath: keyPath] ?? current },
                set: { settings[keyPath: keyPath] = $0 })
    }

    private func groupTitle(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
    }

    private func slider(_ label: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>,
                        step: Double, text: String, isDefault: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: text)
                    .font(.caption.monospacedDigit().weight(isDefault ? .regular : .semibold))
                    .foregroundStyle(isDefault ? Color.secondary : Color.accentColor)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
                .labelsHidden()
        }
    }

    // MARK: - En résumé

    private func summaryCard(_ pair: Outcome.Pair) -> some View {
        let scenario = pair.scenario
        let reference = settings.isModified ? pair.reference : nil
        let balance = scenario.balance
        return MetricCard(title: "En résumé", systemImage: "gauge.with.dots.needle.67percent") {
            HStack(alignment: .top, spacing: 20) {
                gaugeTile("Autosuffisance", value: balance.selfSufficiency, tint: EnergyPalette.battery,
                          detail: "de la consommation sans le réseau",
                          delta: Self.pointsDelta(balance.selfSufficiency, reference?.balance.selfSufficiency))
                gaugeTile("Solaire utilisé", value: balance.selfConsumption, tint: EnergyPalette.solar,
                          detail: "de la production, sur place ou stockée",
                          delta: Self.pointsDelta(balance.selfConsumption, reference?.balance.selfConsumption))
                summaryTile("Réseau", value: Format.kilowattHours(balance.gridWh),
                            detail: Format.currency(balance.gridWh / 1000 * monitor.kwhPrice),
                            delta: reference.flatMap {
                                Self.energyDelta(balance.gridWh - $0.balance.gridWh, lowerIsBetter: true)
                            })
                summaryTile("Soleil en trop", value: Format.kilowattHours(balance.surplusWh),
                            detail: String(localized: "injecté ou perdu"),
                            delta: reference.flatMap {
                                Self.energyDelta(balance.surplusWh - $0.balance.surplusWh, lowerIsBetter: true)
                            })
            }
        }
    }

    private func gaugeTile(_ label: LocalizedStringKey, value: Double?, tint: Color,
                           detail: LocalizedStringKey, delta: Delta?) -> some View {
        HStack(spacing: 10) {
            RatioGauge(value: value, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: value.map { "\(Int(($0 * 100).rounded())) %" } ?? "—")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text(detail).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                deltaView(delta)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func summaryTile(_ label: LocalizedStringKey, value: String, detail: String,
                             delta: Delta?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
            Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary)
            deltaView(delta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Écart à la situation actuelle, en vert quand le scénario fait mieux.
    struct Delta {
        let text: String
        let better: Bool?
    }

    @ViewBuilder
    private func deltaView(_ delta: Delta?) -> some View {
        if let delta {
            Text("\(delta.text) vs actuel")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(delta.better.map { $0 ? Color.green : Color.orange } ?? .secondary)
        }
    }

    static func pointsDelta(_ value: Double?, _ reference: Double?) -> Delta? {
        guard let value, let reference else { return nil }
        let points = Int(((value - reference) * 100).rounded())
        guard points != 0 else { return Delta(text: "=", better: nil) }
        return Delta(text: String(localized: "\(points > 0 ? "+" : "−")\(abs(points)) pts"), better: points > 0)
    }

    static func energyDelta(_ wh: Double, lowerIsBetter: Bool) -> Delta? {
        guard abs(wh) >= 10 else { return Delta(text: "=", better: nil) }
        return Delta(text: "\(wh > 0 ? "+" : "−")\(Format.kilowattHours(abs(wh)))",
                     better: lowerIsBetter ? wh < 0 : wh > 0)
    }

    // MARK: - Flux

    private func flowsCard(_ pair: Outcome.Pair, inputs: Inputs) -> some View {
        let balance = pair.scenario.balance
        let net = balance.solarWh - balance.homeWh
        return MetricCard(title: "Flux d'énergie", systemImage: "arrow.left.arrow.right") {
            VStack(alignment: .leading, spacing: 10) {
                if settings.sky == .forecast, inputs.solar[.forecast]?.isEmpty != false {
                    weatherNotice(inputs)
                }
                HStack(alignment: .firstTextBaseline) {
                    figure("Production prévue", Format.kilowattHours(balance.solarWh))
                    Spacer()
                    figure("Consommation prévue", Format.kilowattHours(balance.homeWh), alignment: .center)
                    Spacer()
                    figure(net >= 0 ? "Surplus" : "Déficit", Format.kilowattHours(abs(net)), alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up").font(.caption2)
                    Text("Ce qui alimente la maison").font(.caption2)
                    Spacer()
                    Image(systemName: "arrow.down").font(.caption2)
                    Text("Ce que le soleil produit en plus").font(.caption2)
                }
                .foregroundStyle(.secondary)
                FlowChart(steps: pair.scenario.steps, domain: inputs.start...inputs.end,
                          axisHours: inputs.horizonHours > 24 ? 6 : 3, hover: hover)
                    .equatable()
                FlowLegend()
                Divider().padding(.vertical, 4)
                Text("Bilan sur \(inputs.horizonHours) h").font(.caption.weight(.semibold))
                BalanceBars(balance: balance)
                    .equatable()
            }
        }
    }

    private func weatherNotice(_ inputs: Inputs) -> some View {
        HStack(spacing: 6) {
            if inputs.weatherError == nil { ProgressView().controlSize(.small) }
            Group {
                if let error = inputs.weatherError {
                    Text("Prévision météo indisponible : \(error)")
                } else {
                    Text("Chargement de la prévision météo…")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Stockage

    private func storageCard(_ pair: Outcome.Pair, inputs: Inputs) -> some View {
        let storage = pair.scenario.storage
        let reference = settings.isModified ? pair.reference.storage : nil
        var series: [ProjectionChart.Series] = []
        if let reference {
            series.append(.init(name: String(localized: "Actuel"), color: .secondary,
                                points: reference.levels, filled: false))
        }
        series.append(.init(name: String(localized: "Niveau projeté"), color: EnergyPalette.battery,
                            points: storage.levels, filled: true))
        let assumed = (settings.floor == nil && inputs.current?.knownFloor == nil)
            || (settings.ceiling == nil && inputs.current?.knownCeiling == nil)
        return MetricCard(title: "Stockage", systemImage: "battery.75percent") {
            VStack(alignment: .leading, spacing: 14) {
                if assumed {
                    Label("L'appareil n'a pas transmis sa réserve ou son plafond : valeurs supposées (réserve 10 %, plafond 100 %), à ajuster dans le scénario.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                    GridRow {
                        autonomyTile(storage, reference: reference, inputs: inputs)
                        fullTile(storage, inputs: inputs)
                    }
                    GridRow {
                        reserveTile(storage)
                        gridTile(storage, start: inputs.start)
                    }
                }
                ProjectionChart(
                    series: series, domain: inputs.start...inputs.end, unit: "%", fixedDomain: 0...100,
                    rules: [.init(value: storage.floor, label: String(localized: "Réserve")),
                            .init(value: storage.ceiling, label: String(localized: "Plafond"))],
                    title: String(localized: "Niveau de batterie projeté"), hover: hover,
                    axisHours: inputs.horizonHours > 24 ? 6 : 3)
                    .equatable()
                if reference != nil {
                    HStack(spacing: 14) {
                        legend("Scénario", color: EnergyPalette.battery)
                        legend("Situation actuelle", color: .secondary)
                    }
                }
            }
        }
    }

    private func gapCard(_ inputs: Inputs) -> some View {
        MetricCard(title: "Projection", systemImage: "chart.line.uptrend.xyaxis") {
            Group {
                if !inputs.hasSite {
                    Text("Renseignez la position de l'installation (Réglages → Installation) pour obtenir une prévision.")
                } else if !inputs.hasPanelArrays {
                    Text("Renseignez vos champs de panneaux (Réglages → Installation) pour obtenir une prévision.")
                } else if settings.sky == .forecast, inputs.solar[.forecast]?.isEmpty != false {
                    weatherNotice(inputs)
                } else if !inputs.hasConsumption {
                    Text("La projection attend quelques jours de mesures de consommation.")
                } else if inputs.current == nil {
                    Text("Le niveau de la batterie n'est pas encore connu.")
                } else {
                    Text("Il faut quelques jours de mesures de la batterie pour calibrer la projection.")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func autonomyTile(_ storage: Outcome.Storage, reference: Outcome.Storage?,
                              inputs: Inputs) -> some View {
        let summary = storage.summary
        let until = summary.simulatedUntil
        let start = inputs.start
        let change = reference.flatMap { Self.autonomyChange(summary, $0.summary, end: inputs.end) }
        return tile("Autonomie", systemImage: "hourglass") {
            if summary.startsAtReserve {
                Text("Réserve atteinte")
            } else if let date = summary.reserveReachedAt {
                Text("jusqu'à \(Self.clock(date, from: start))")
            } else if storage.truncated {
                Text("au moins jusqu'à \(Self.clock(until, from: start))")
            } else {
                Text("plus de \(inputs.horizonHours) h")
            }
        } detail: {
            if summary.startsAtReserve {
                Text("La maison est alimentée par le soleil et le réseau.")
            } else if let date = summary.reserveReachedAt {
                Text("dans \(Self.duration(date.timeIntervalSince(.now))), puis le réseau prend le relais")
            } else if storage.truncated {
                Text("Projection arrêtée à \(Self.clock(until, from: start)) : prévision météo ou consommation type incomplète au-delà.")
            } else {
                Text("La batterie ne descend pas à sa réserve (\(Int(storage.floor.rounded())) %).")
            }
            deltaView(change)
        }
    }

    /// Écart d'autonomie, quand l'une au moins des deux projections atteint
    /// la réserve (l'autre tient alors jusqu'à la fin de l'horizon).
    static func autonomyChange(_ scenario: EnergyForecast.Storage, _ reference: EnergyForecast.Storage,
                               end: Date) -> Delta? {
        guard !scenario.startsAtReserve, !reference.startsAtReserve,
              scenario.reserveReachedAt != nil || reference.reserveReachedAt != nil else { return nil }
        let seconds = (scenario.reserveReachedAt ?? end).timeIntervalSince(reference.reserveReachedAt ?? end)
        guard abs(seconds) >= 15 * 60 else { return Delta(text: "=", better: nil) }
        return Delta(text: "\(seconds > 0 ? "+" : "−")\(duration(abs(seconds)))", better: seconds > 0)
    }

    private func fullTile(_ storage: Outcome.Storage, inputs: Inputs) -> some View {
        let summary = storage.summary
        let start = inputs.start
        return tile("Batterie pleine", systemImage: "battery.100percent") {
            if summary.startsFull {
                Text("Pleine")
            } else if let date = summary.fullAt {
                Text("vers \(Self.clock(date, from: start))")
            } else if storage.truncated {
                Text("pas avant \(Self.clock(summary.simulatedUntil, from: start))")
            } else {
                Text("pas prévue")
            }
        } detail: {
            if let date = summary.fullAt {
                Text("dans \(Self.duration(date.timeIntervalSince(.now))) (plafond \(Int(storage.ceiling.rounded())) %)")
            } else if storage.truncated, !summary.startsFull {
                Text("Projection arrêtée à \(Self.clock(summary.simulatedUntil, from: start)) : prévision météo ou consommation type incomplète au-delà.")
            } else if !summary.startsFull {
                Text("Le soleil des \(inputs.horizonHours) prochaines heures ne suffit pas à la remplir.")
            } else {
                Text("Plafond de charge : \(Int(storage.ceiling.rounded())) %")
            }
        }
    }

    private func reserveTile(_ storage: Outcome.Storage) -> some View {
        let summary = storage.summary
        return tile("Réserve", systemImage: "bolt.batteryblock") {
            Text(verbatim: Format.kilowattHours(summary.usableWh))
        } detail: {
            if let duration = summary.usableDuration {
                Text("≈ \(Self.duration(duration)) de consommation type, sans soleil")
            } else {
                Text("au-dessus de la réserve de \(Int(storage.floor.rounded())) %")
            }
        }
    }

    private func gridTile(_ storage: Outcome.Storage, start: Date) -> some View {
        let summary = storage.summary
        return tile("Réseau prévu", systemImage: "bolt.horizontal") {
            Text(verbatim: Format.kilowattHours(summary.gridWh))
        } detail: {
            if let first = summary.gridSpans.first {
                let more = summary.gridSpans.count > 1
                Text("de \(Self.clock(first.start, from: start)) à \(Self.clock(first.end, from: start))\(more ? " …" : "")")
            } else {
                Text("Aucun soutirage prévu.")
            }
        }
    }

    private var methodNote: some View {
        Group {
            if let inputs, inputs.calibrated, let calibration = inputs.calibration {
                Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie, calibrée sur vos mesures (\(Int(calibration.whPerPointDischarging.rounded())) Wh par point de niveau en décharge, \(Int(calibration.whPerPointCharging.rounded())) en charge). La consommation type est la moyenne des 7 derniers jours. La charge depuis le réseau sous la réserve n'est pas modélisée.")
            } else {
                Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie. La consommation type est la moyenne des 7 derniers jours. La charge depuis le réseau sous la réserve n'est pas modélisée.")
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Éléments

    private func figure(_ label: LocalizedStringKey, _ value: String,
                        alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
    }

    private func tile<Value: View, Detail: View>(_ label: LocalizedStringKey, systemImage: String,
                                                 @ViewBuilder value: () -> Value,
                                                 @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            value()
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
            detail()
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ label: LocalizedStringKey, color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule()
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                .frame(width: 18, height: 2)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// « 07:15 », « 07:15 demain », « 07:15 après-demain ».
    static func clock(_ date: Date, from start: Date) -> String {
        let time = HourLabel.text(date)
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: start) { return time }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                           to: calendar.startOfDay(for: date)).day ?? 1
        return days <= 1 ? String(localized: "\(time) demain") : String(localized: "\(time) après-demain")
    }

    /// « 15 h 20 », « 45 min ».
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int((interval / 60).rounded()))
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return String(localized: "\(rest) min") }
        return rest == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(rest)")
    }
}

// MARK: - Hypothèses

/// Réglages du scénario. Les réglages de batterie à nil suivent la valeur
/// actuelle de l'appareil.
struct ScenarioSettings: Equatable {
    enum Sky: String, CaseIterable, Hashable {
        case forecast, clear, overcast

        var label: LocalizedStringKey {
            switch self {
            case .forecast: "Prévision"
            case .clear: "Ciel clair"
            case .overcast: "Couvert"
            }
        }
    }

    enum Appliance: String, CaseIterable, Hashable {
        case none, washer, oven, dishwasher, car, custom

        var label: LocalizedStringKey {
            switch self {
            case .none: "Aucun"
            case .washer: "Lave-linge (2 kW, 2 h)"
            case .oven: "Four (2,5 kW, 1 h)"
            case .dishwasher: "Lave-vaisselle (1,8 kW, 1 h 30)"
            case .car: "Voiture électrique (3,7 kW, 4 h)"
            case .custom: "Personnalisé"
            }
        }

        var preset: (watts: Double, hours: Double)? {
            switch self {
            case .none, .custom: nil
            case .washer: (2000, 2)
            case .oven: (2500, 1)
            case .dishwasher: (1800, 1.5)
            case .car: (3700, 4)
            }
        }
    }

    /// Valeur du curseur de limite de sortie qui veut dire « sans limite ».
    static let unlimitedOutput = 2400.0

    var horizonHours = 24
    var sky = Sky.forecast
    var solarPercent = 100.0
    /// Consommation visée (kWh par jour), nil = celle mesurée.
    var targetDailyKWh: Double?
    /// Talon visé (W), nil = celui mesuré.
    var baseloadWatts: Double?
    var appliance = Appliance.none
    var applianceWatts = 2000.0
    var applianceHours = 2.0
    var applianceStartHours = 2.0
    var level: Double?
    var floor: Double?
    var ceiling: Double?
    var outputLimit: Double?

    /// Réglages neutres (situation actuelle) au même horizon.
    var neutral: ScenarioSettings {
        var neutral = ScenarioSettings()
        neutral.horizonHours = horizonHours
        return neutral
    }

    /// Le scénario diffère de la situation actuelle (l'horizon n'est pas une hypothèse).
    var isModified: Bool { self != neutral }

    mutating func reset() { self = neutral }

    func scenario(start: Date) -> EnergyForecast.Scenario {
        EnergyForecast.Scenario(
            solarFactor: solarPercent / 100, targetDailyWh: targetDailyKWh.map { $0 * 1000 },
            baseloadWatts: baseloadWatts,
            extraLoads: appliance == .none ? [] : [
                .init(watts: applianceWatts, start: start.addingTimeInterval(applianceStartHours * 3600),
                      duration: applianceHours * 3600),
            ])
    }

    func battery(current: ProjectionsView.CurrentBattery) -> EnergyForecast.Battery {
        let limit: Double? = if let outputLimit {
            outputLimit >= Self.unlimitedOutput ? nil : outputLimit
        } else {
            current.outputLimit
        }
        let floor = floor ?? current.floor
        return EnergyForecast.Battery(level: level ?? current.level, floor: floor,
                                      ceiling: max(ceiling ?? current.ceiling, floor), outputLimit: limit)
    }
}

// MARK: - Résultat

/// Une projection calculée : flux au quart d'heure, bilan et repères de stockage.
struct Outcome {
    struct Storage {
        let summary: EnergyForecast.Storage
        let floor: Double
        let ceiling: Double
        /// Niveau projeté (%).
        let levels: [ChartPoint]
        /// La simulation s'arrête avant la fin de l'horizon.
        let truncated: Bool
    }

    /// Le scénario et la situation actuelle, calculés sur les mêmes entrées.
    struct Pair {
        let scenario: Outcome
        let reference: Outcome
    }

    let steps: [EnergyForecast.Step]
    let balance: EnergyForecast.Balance
    let storage: Storage

    static func pair(inputs: ProjectionsView.Inputs, settings: ScenarioSettings) -> Pair? {
        guard let current = inputs.current, let calibration = inputs.calibration, inputs.hasConsumption,
              let solar = inputs.solar[settings.sky], !solar.isEmpty
        else { return nil }
        let calendar = Calendar.current
        let profile = inputs.loadProfile
        let base: (Date) -> Double? = { EnergyForecast.value(of: profile, at: $0, calendar: calendar) }
        let hypotheses = settings.scenario(start: inputs.start)
        let scenario = make(solar: hypotheses.solar(solar), load: hypotheses.load(base, shape: inputs.loadShape),
                            battery: settings.battery(current: current),
                            calibration: calibration, inputs: inputs)
        // Référence : prévision météo et réglages actuels. Sans météo, il n'y
        // a pas de référence à comparer : le scénario sert de référence.
        let forecast = inputs.solar[.forecast] ?? []
        let reference = forecast.isEmpty
            ? scenario
            : make(solar: forecast, load: base, battery: settings.neutral.battery(current: current),
                   calibration: calibration, inputs: inputs)
        return Pair(scenario: scenario, reference: reference)
    }

    private static func make(solar: [SolarForecast.Point], load: @escaping (Date) -> Double?,
                             battery: EnergyForecast.Battery, calibration: EnergyForecast.Calibration,
                             inputs: ProjectionsView.Inputs) -> Outcome {
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: solar, load: load)
        let summary = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: inputs.start, load: load)
        let levels = [ChartPoint(date: inputs.start, value: battery.level)]
            + steps.map { ChartPoint(date: $0.date.addingTimeInterval(900), value: $0.level) }
        return Outcome(steps: steps, balance: EnergyForecast.balance(steps),
                       storage: Storage(summary: summary, floor: battery.floor, ceiling: battery.ceiling,
                                        levels: levels, truncated: summary.simulatedUntil < inputs.end))
    }
}

/// Courbes prévues sur une fenêtre glissante : pointillés sur remplissage pâle,
/// mêmes graduations et même survol que les courbes de Mesures.
struct ProjectionChart: View, Equatable {
    struct Series: Equatable {
        let name: String
        let color: Color
        let points: [ChartPoint]
        let filled: Bool
    }

    struct Rule: Equatable {
        let value: Double
        let label: String
    }

    let series: [Series]
    let domain: ClosedRange<Date>
    let unit: String
    var fixedDomain: ClosedRange<Double>?
    var rules: [Rule] = []
    let title: String
    let hover: HoverState
    var axisHours = 3

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.series == rhs.series && lhs.domain == rhs.domain && lhs.unit == rhs.unit
            && lhs.fixedDomain == rhs.fixedDomain && lhs.rules == rhs.rules
            && lhs.title == rhs.title && lhs.hover === rhs.hover && lhs.axisHours == rhs.axisHours
    }

    private struct Point: Identifiable {
        let id: Int
        let serie: Int
        let date: Date
        let value: Double
    }

    var body: some View {
        let points = series.enumerated().flatMap { serie, item in
            item.points.enumerated().map { Point(id: serie * 100_000 + $0.offset, serie: serie,
                                                 date: $0.element.date, value: $0.element.value) }
        }
        let fills = series.map {
            LinearGradient(colors: [$0.color.opacity($0.filled ? 0.18 : 0), $0.color.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
        }
        Chart {
            ForEach(points) { point in
                let item = series[point.serie]
                if item.filled {
                    AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                             yEnd: .value(unit, point.value), series: .value("Série", item.name))
                        .foregroundStyle(fills[point.serie])
                }
                LineMark(x: .value("Heure", point.date), y: .value(unit, point.value),
                         series: .value("Série", item.name))
                    .foregroundStyle(item.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            ForEach(rules, id: \.label) { rule in
                RuleMark(y: .value(unit, rule.value))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
                    .annotation(position: .top, alignment: .leading, spacing: 1) {
                        Text(verbatim: "\(rule.label) \(Self.format(rule.value)) \(unit)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartXAxis { DayChartLayout.hourAxis(every: axisHours) }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        DayChartLayout.yLabel("\(Self.format(number)) \(unit)")
                    }
                }
            }
        }
        .modifier(ProjectionYDomain(domain: fixedDomain))
        .modifier(SharedHover(hover: hover, domain: domain, stepMinutes: 15, text: valueText(at:)))
        .frame(height: DayChartLayout.height)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, xTitle: String(localized: "Heure"), unit: unit,
            series: series.map { item in
                .init(name: item.name, points: item.points.map { (HourLabel.text($0.date), $0.value) })
            }))
    }

    /// Valeur de chaque série au quart d'heure le plus proche.
    private func valueText(at date: Date) -> String {
        series.compactMap { item in
            let nearest = item.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= 900 else { return nil }
            return series.count > 1
                ? "\(item.name) \(Self.format(nearest.value)) \(unit)"
                : "\(Self.format(nearest.value)) \(unit)"
        }
        .joined(separator: " · ")
        .nonEmpty ?? "—"
    }

    private static func format(_ value: Double) -> String {
        let magnitude = abs(value)
        return magnitude < 10 && magnitude != magnitude.rounded()
            ? value.formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(0)))
    }
}

private struct ProjectionYDomain: ViewModifier {
    let domain: ClosedRange<Double>?
    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
