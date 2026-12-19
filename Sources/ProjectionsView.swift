import Charts
import SwiftUI
import ZendureCore

/// Rubrique « Projections » : les prochaines heures, et ce qu'elles
/// deviendraient sous d'autres hypothèses.
///
/// - En haut, la journée en un graphique (niveau de batterie sur fond des
///   moments solaires et réseau) et une phrase : jusqu'où tient la batterie,
///   ce que coûtera le réseau.
/// - « Et si… » : trois réglages visuels (ciel, consommation, appareil placé
///   d'un clic sur le graphique), le reste dans « Réglages avancés ».
///   Simulation seulement : rien n'est envoyé à l'appareil.
/// - Le détail des flux et de la batterie, replié.
///
/// Les entrées lourdes (courbes solaires, profil, calibration) viennent du
/// `ProjectionService`, recalculées une fois par minute ; un réglage du
/// scénario ne relance que la simulation.
struct ProjectionsView: View {
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var projections: ProjectionService
    @State private var inputs: ProjectionInputs?
    @State private var settings = ScenarioSettings()
    @State private var result: Outcome.Pair?
    @State private var hover = HoverState()
    @State private var showsAdvanced = false
    @State private var showsDetails = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let inputs {
                    if let result {
                        heroCard(result, inputs: inputs)
                    } else {
                        gapCard(inputs)
                    }
                    scenarioCard(inputs)
                    if let result {
                        detailsCard(result, inputs: inputs)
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
        // Chiffres à l'instant de l'ouverture : le service recalcule, et son
        // numéro de calcul déclenche l'unique application des entrées.
        .task { projections.refresh() }
        .onChange(of: projections.snapshot?.generation, initial: true) { applyInputs() }
        .onChange(of: settings.horizonHours) { applyInputs() }
        .onChange(of: settings) { recompute() }
        .onChange(of: monitor.tariff) {
            // Sans heures creuses, l'option n'a plus d'objet : elle ne laisse
            // pas le scénario marqué comme modifié.
            if !monitor.tariff.hasOffPeak { settings.gridCharging = false }
            recompute()
        }
        // Plafond de charge perdu : même chose, l'option n'a plus d'objet.
        .onChange(of: inputs?.current?.inputLimit) { _, limit in
            if limit == nil { settings.gridCharging = false }
        }
    }

    // MARK: - Entrées

    /// Reprend les entrées de l'horizon choisi, calculées par le service.
    private func applyInputs() {
        let hours = settings.horizonHours
        let new = projections.snapshot?.inputs[hours]
        // Mêmes entrées (le cas le plus courant, à chaque minute) : rien à refaire.
        guard new != inputs else { return }
        inputs = new
        if settings.applianceStartHours > Double(hours - 1) {
            settings.applianceStartHours = Double(hours - 1)
        }
        recompute()
    }

    private func recompute() {
        guard let inputs else { result = nil; return }
        result = Outcome.pair(inputs: inputs, settings: settings, tariff: monitor.tariff)
    }

    // MARK: - Scénario

    /// Trois réglages visuels — ciel, maison, appareil — et le reste replié.
    private func scenarioCard(_ inputs: ProjectionInputs) -> some View {
        MetricCard(title: "Et si…", systemImage: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 32) {
                    control("Ciel") {
                        Picker("Ciel", selection: $settings.sky) {
                            ForEach(ScenarioSettings.Sky.allCases, id: \.self) { sky in
                                Image(systemName: sky.systemImage)
                                    .help(Text(sky.label))
                                    .accessibilityLabel(Text(sky.label))
                                    .tag(sky)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.large)
                        .fixedSize()
                        Text(settings.sky.label).font(.caption2).foregroundStyle(.secondary)
                    }
                    control("Maison") {
                        houseControl(inputs)
                    }
                    .frame(maxWidth: 320)
                    // Clé distincte de « Appareil » (réglages, feuille des limites), traduite
                    // « Device » : ici c'est un appareil ménager, « Appliance ».
                    control("Appareil ajouté") {
                        HStack(spacing: 6) {
                            ForEach(ScenarioSettings.Appliance.icons, id: \.self) { appliance in
                                applianceButton(appliance, inputs: inputs)
                            }
                        }
                        Text(settings.appliance == .none
                             ? String(localized: "Ajoutez un appareil, puis cliquez sur le graphique pour le placer.")
                             : String(localized: "\(Format.watts(settings.applianceWatts)) pendant \(Self.duration(settings.applianceHours * 3600)) — cliquez sur le graphique pour le déplacer."))
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 260)
                    Spacer(minLength: 0)
                    Button {
                        settings.reset()
                    } label: {
                        Label("Revenir à aujourd'hui", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!settings.isModified)
                }
                DisclosureGroup(isExpanded: $showsAdvanced) {
                    advancedControls(inputs)
                        .padding(.top, 8)
                } label: {
                    Text("Réglages avancés").font(.callout)
                }
            }
        }
    }

    private func control<Content: View>(_ title: LocalizedStringKey,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
    }

    /// Un seul curseur : la consommation de la journée, partie de la mesure.
    @ViewBuilder
    private func houseControl(_ inputs: ProjectionInputs) -> some View {
        if let shape = inputs.loadShape {
            let measuredKWh = shape.dailyWh / 1000
            let target = settings.targetDailyKWh ?? measuredKWh
            HStack(spacing: 8) {
                Image(systemName: "house").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { target }, set: { settings.targetDailyKWh = $0 }),
                       in: 1...max(40, (measuredKWh * 2).rounded(.up)), step: 0.5)
                    .labelsHidden()
                Image(systemName: "house.fill").font(.title3).foregroundStyle(.secondary)
            }
            Text(settings.targetDailyKWh == nil
                 ? String(localized: "\(Self.kWh(target)) /jour, comme d'habitude")
                 : String(localized: "\(Self.kWh(target)) /jour (habituel : \(Self.kWh(measuredKWh)))"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(settings.targetDailyKWh == nil ? Color.secondary : Color.accentColor)
        } else {
            Text("En attente de quelques jours de mesures.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func applianceButton(_ appliance: ScenarioSettings.Appliance, inputs: ProjectionInputs) -> some View {
        let selected = settings.appliance == appliance
        return Button {
            if selected {
                settings.appliance = .none
            } else {
                settings.appliance = appliance
                if let preset = appliance.preset {
                    settings.applianceWatts = preset.watts
                    settings.applianceHours = preset.hours
                }
                settings.applianceStartHours = Self.sunniestStart(inputs: inputs, hours: settings.applianceHours)
            }
        } label: {
            Image(systemName: appliance.systemImage)
                .font(.title3)
                .frame(width: 40, height: 32)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? EnergyPalette.home : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(Text(appliance.label))
        .accessibilityLabel(Text(appliance.label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Départ (heures après le début) qui centre l'appareil sur le pic solaire prévu.
    static func sunniestStart(inputs: ProjectionInputs, hours: Double) -> Double {
        let solar = (inputs.solar[.forecast] ?? []).prefix(96)
        guard let peak = solar.max(by: { $0.watts < $1.watts }), peak.watts > 0 else { return 2 }
        let offset = peak.date.timeIntervalSince(inputs.start) / 3600 - hours / 2
        return min(max((offset * 4).rounded() / 4, 0), Double(inputs.horizonHours - 1))
    }

    /// Tout ce qui affine le scénario sans être nécessaire pour l'essayer.
    private func advancedControls(_ inputs: ProjectionInputs) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 10) {
            GridRow {
                VStack(alignment: .leading, spacing: 10) {
                    groupTitle("Période", systemImage: "clock")
                    Picker("Horizon", selection: $settings.horizonHours) {
                        Text("24 h").tag(24)
                        Text("48 h").tag(48)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    groupTitle("Soleil", systemImage: "sun.max")
                    slider("Production", value: $settings.solarPercent, in: 25...150, step: 5,
                           text: "\(Int(settings.solarPercent)) %", isDefault: settings.solarPercent == 100)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    groupTitle("Consommation", systemImage: "house")
                    if let shape = inputs.loadShape {
                        consumptionTargetControls(shape)
                    }
                    if settings.appliance != .none {
                        slider("Puissance de l'appareil", value: $settings.applianceWatts, in: 300...7400, step: 100,
                               text: Format.watts(settings.applianceWatts), isDefault: false)
                        slider("Durée", value: $settings.applianceHours, in: 0.25...8, step: 0.25,
                               text: Self.duration(settings.applianceHours * 3600), isDefault: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                batteryControls(inputs)
            }
        }
    }

    /// Consommation cible (kWh par jour) et talon (W), partis des valeurs
    /// mesurées. Au-dessus du talon, la forme des journées mesurées est
    /// conservée et mise à l'échelle pour atteindre la cible.
    @ViewBuilder
    private func consumptionTargetControls(_ shape: EnergyForecast.LoadShape) -> some View {
        let measuredKWh = shape.dailyWh / 1000
        let target = settings.targetDailyKWh ?? measuredKWh
        let baseload = settings.baseloadWatts ?? shape.baseloadWatts
        let baseloadRange = 0...max(1500, (shape.baseloadWatts * 3 / 50).rounded(.up) * 50)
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

    private func batteryControls(_ inputs: ProjectionInputs) -> some View {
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
            gridChargingControls(inputs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Charge depuis le réseau en heures creuses : absente sans tarif heures
    /// creuses (rien ne change à l'écran tant qu'il n'est pas activé),
    /// grisée sans plafond de charge AC connu.
    @ViewBuilder
    private func gridChargingControls(_ inputs: ProjectionInputs) -> some View {
        if monitor.tariff.hasOffPeak {
            let battery = inputs.current.map { settings.battery(current: $0) }
            gridChargingOptions(inputLimit: inputs.current?.inputLimit,
                                floor: battery?.floor ?? 0, ceiling: battery?.ceiling ?? 100)
        }
    }

    /// Le niveau visé est affiché tel que la simulation l'applique : entre la
    /// réserve et le plafond effectifs.
    @ViewBuilder
    private func gridChargingOptions(inputLimit: Double?, floor: Double, ceiling: Double) -> some View {
        let upper = max(ceiling, 20)
        let target = min(max(settings.gridChargeTarget, floor), upper)
        Toggle("Charger depuis le réseau en heures creuses", isOn: $settings.gridCharging)
            .font(.caption)
            .disabled(inputLimit == nil)
        if let inputLimit {
            slider("Niveau visé", value: Binding(get: { target }, set: { settings.gridChargeTarget = $0 }),
                   in: 10...upper, step: 5,
                   text: "\(Int(target.rounded())) %", isDefault: !settings.gridCharging)
                .disabled(!settings.gridCharging)
            Text("Pendant les heures creuses, la batterie charge depuis le réseau à \(Format.watts(inputLimit)) (limite de charge de l'appareil) jusqu'au niveau visé. Simulation seulement : rien n'est envoyé à l'appareil.")
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("La limite de charge de l'appareil n'est pas connue : la charge depuis le réseau ne peut pas être simulée.")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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

    /// La journée en un graphique et une phrase : jusqu'où tient la batterie,
    /// ce que coûtera le réseau.
    private func heroCard(_ pair: Outcome.Pair, inputs: ProjectionInputs) -> some View {
        let scenario = pair.scenario
        let storage = scenario.storage
        let summary = storage.summary
        let balance = scenario.balance
        let reference = settings.isModified ? pair.reference : nil
        let start = inputs.start
        var markers: [DayStoryChart.Marker] = []
        if let date = summary.fullAt, !summary.startsFull {
            markers.append(.init(date: date, level: storage.ceiling,
                                 label: String(localized: "Pleine · \(Self.clock(date, from: start))")))
        }
        if let date = summary.reserveReachedAt, !summary.startsAtReserve {
            markers.append(.init(date: date, level: storage.floor,
                                 label: String(localized: "Réserve · \(Self.clock(date, from: start))")))
        }
        var appliance: DayStoryChart.Appliance?
        if settings.appliance != .none {
            let begin = start.addingTimeInterval(settings.applianceStartHours * 3600)
            appliance = .init(start: begin, end: begin.addingTimeInterval(settings.applianceHours * 3600),
                              systemImage: settings.appliance.systemImage)
        }
        let assumed = (settings.floor == nil && inputs.current?.knownFloor == nil)
            || (settings.ceiling == nil && inputs.current?.knownCeiling == nil)
        return MetricCard(title: settings.isModified ? "Votre scénario" : "Les \(inputs.horizonHours) prochaines heures",
                          systemImage: "battery.75percent") {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: Self.verdict(storage: storage, balance: balance, cost: scenario.gridCost,
                                            horizonHours: inputs.horizonHours, start: start))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if settings.sky == .forecast, inputs.solar[.forecast]?.isEmpty != false {
                    weatherNotice(inputs)
                }
                HStack(alignment: .top, spacing: 20) {
                    autonomyTile(storage, reference: reference?.storage, inputs: inputs)
                    summaryTile("Réseau", value: Format.kilowattHours(balance.gridImportWh),
                                detail: Self.gridDetail(balance, cost: scenario.gridCost),
                                delta: reference.flatMap {
                                    Self.energyDelta(balance.gridImportWh - $0.balance.gridImportWh, lowerIsBetter: true)
                                })
                    gaugeTile("Autosuffisance", value: balance.selfSufficiency, tint: EnergyPalette.battery,
                              detail: "de la consommation sans le réseau",
                              delta: Self.pointsDelta(balance.selfSufficiency, reference?.balance.selfSufficiency))
                }
                DayStoryChart(
                    levels: storage.levels, reference: reference?.storage.levels ?? [],
                    steps: scenario.steps, floor: storage.floor, ceiling: storage.ceiling,
                    markers: markers, appliance: appliance, domain: start...inputs.end,
                    axisHours: inputs.horizonHours > 24 ? 6 : 3,
                    onPlace: settings.appliance == .none ? nil : { date in
                        let hours = date.timeIntervalSince(start) / 3600 - settings.applianceHours / 2
                        settings.applianceStartHours = min(max((hours * 4).rounded() / 4, 0),
                                                           Double(inputs.horizonHours - 1))
                    })
                    .equatable()
                HStack(spacing: 16) {
                    Text("Qui alimente la maison :").font(.caption2).foregroundStyle(.secondary)
                    swatch("le soleil", systemImage: "sun.max.fill", tint: EnergyPalette.solar) {
                        RoundedRectangle(cornerRadius: 2).fill(EnergyPalette.solar.opacity(0.45))
                    }
                    swatch("la batterie", systemImage: "battery.75percent", tint: EnergyPalette.battery) {
                        RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                    }
                    swatch("le réseau", systemImage: "bolt.horizontal.fill", tint: EnergyPalette.grid) {
                        GridHatch().clipShape(RoundedRectangle(cornerRadius: 2))
                    }
                    if reference != nil {
                        legend("Sans changement", color: .secondary)
                    }
                    Spacer()
                    Text("Réserve \(Int(storage.floor.rounded())) % · plafond \(Int(storage.ceiling.rounded())) %")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if assumed {
                    Label("Réserve ou plafond non transmis par l'appareil : valeurs supposées, réglables dans « Réglages avancés ».",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// « La batterie tient jusqu'à 20:10. Le réseau fournira 10,5 kWh (2,10 €). »
    /// `cost` : le coût de l'énergie prise au réseau, au prix de son heure.
    static func verdict(storage: Outcome.Storage, balance: EnergyForecast.Balance, cost: Double,
                        horizonHours: Int, start: Date) -> String {
        let summary = storage.summary
        let battery: String = if summary.startsAtReserve {
            String(localized: "La batterie est à sa réserve : la maison vit du soleil et du réseau.")
        } else if let date = summary.reserveReachedAt {
            String(localized: "La batterie tient jusqu'à \(clock(date, from: start)).")
        } else if storage.truncated {
            String(localized: "La batterie tient au moins jusqu'à \(clock(summary.simulatedUntil, from: start)).")
        } else {
            String(localized: "La batterie tient les \(horizonHours) heures.")
        }
        let grid: String = balance.gridImportWh >= 50
            ? String(localized: "Le réseau fournira \(Format.kilowattHours(balance.gridImportWh)) (\(Format.currency(cost))).")
            : String(localized: "Aucun recours au réseau.")
        return "\(battery) \(grid)"
    }

    /// « 2,10 € », et la part prise pour charger la batterie quand il y en a.
    static func gridDetail(_ balance: EnergyForecast.Balance, cost: Double) -> String {
        guard balance.gridToBatteryWh >= 50 else { return Format.currency(cost) }
        return String(localized: "\(Format.currency(cost)) · dont \(Format.kilowattHours(balance.gridToBatteryWh)) pour charger la batterie")
    }

    private func swatch<Fill: View>(_ label: LocalizedStringKey, systemImage: String, tint: Color,
                                    @ViewBuilder fill: () -> Fill) -> some View {
        HStack(spacing: 5) {
            fill().frame(width: 18, height: 12)
            Image(systemName: systemImage).font(.caption2).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// Le détail, replié : flux au quart d'heure, bilan, repères de stockage.
    private func detailsCard(_ pair: Outcome.Pair, inputs: ProjectionInputs) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            DisclosureGroup(isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: 16) {
                    flowsCard(pair, inputs: inputs)
                    storageCard(pair, inputs: inputs)
                }
                .padding(.top, 8)
            } label: {
                Text("Détail des flux et de la batterie").font(.callout)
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

    private func flowsCard(_ pair: Outcome.Pair, inputs: ProjectionInputs) -> some View {
        let balance = pair.scenario.balance
        let net = balance.solarWh - balance.homeWh
        return MetricCard(title: "Flux d'énergie", systemImage: "arrow.left.arrow.right") {
            VStack(alignment: .leading, spacing: 10) {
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
                if balance.gridToBatteryWh >= 50 {
                    // Les barres ne montrent que ce qui alimente la maison.
                    Text("En plus : \(Format.kilowattHours(balance.gridToBatteryWh)) du réseau vers la batterie (heures creuses).")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func weatherNotice(_ inputs: ProjectionInputs) -> some View {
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

    private func storageCard(_ pair: Outcome.Pair, inputs: ProjectionInputs) -> some View {
        let storage = pair.scenario.storage
        let balance = pair.scenario.balance
        let reference = settings.isModified ? pair.reference : nil
        return MetricCard(title: "Batterie et soleil", systemImage: "battery.75percent") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                GridRow {
                    fullTile(storage, inputs: inputs)
                    reserveTile(storage)
                }
                GridRow {
                    gaugeTile("Solaire utilisé", value: balance.selfConsumption, tint: EnergyPalette.solar,
                              detail: "de la production, sur place ou stockée",
                              delta: Self.pointsDelta(balance.selfConsumption, reference?.balance.selfConsumption))
                    summaryTile("Soleil en trop", value: Format.kilowattHours(balance.surplusWh),
                                detail: String(localized: "injecté ou perdu"),
                                delta: reference.flatMap {
                                    Self.energyDelta(balance.surplusWh - $0.balance.surplusWh, lowerIsBetter: true)
                                })
                }
            }
        }
    }

    private func gapCard(_ inputs: ProjectionInputs) -> some View {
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
                              inputs: ProjectionInputs) -> some View {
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

    private func fullTile(_ storage: Outcome.Storage, inputs: ProjectionInputs) -> some View {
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

    private var methodNote: some View {
        Group {
            if let inputs, inputs.calibrated, let calibration = inputs.calibration {
                if monitor.tariff.hasOffPeak {
                    Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie, calibrée sur vos mesures (\(Int(calibration.whPerPointDischarging.rounded())) Wh par point de niveau en décharge, \(Int(calibration.whPerPointCharging.rounded())) en charge). La consommation type est la moyenne des 7 derniers jours. La charge depuis le réseau n'est modélisée que par l'option heures creuses des réglages avancés.")
                } else {
                    Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie, calibrée sur vos mesures (\(Int(calibration.whPerPointDischarging.rounded())) Wh par point de niveau en décharge, \(Int(calibration.whPerPointCharging.rounded())) en charge). La consommation type est la moyenne des 7 derniers jours. La charge depuis le réseau sous la réserve n'est pas modélisée.")
                }
            } else if monitor.tariff.hasOffPeak {
                Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie. La consommation type est la moyenne des 7 derniers jours. La charge depuis le réseau n'est modélisée que par l'option heures creuses des réglages avancés.")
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
        case clear, forecast, overcast

        var systemImage: String {
            switch self {
            case .forecast: "cloud.sun"
            case .clear: "sun.max"
            case .overcast: "cloud"
            }
        }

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

        /// Les appareils proposés en icônes.
        static let icons: [Appliance] = [.washer, .dishwasher, .oven, .car]

        var systemImage: String {
            switch self {
            case .none: "xmark"
            case .washer: "washer"
            case .oven: "oven"
            case .dishwasher: "dishwasher"
            case .car: "car.side"
            case .custom: "powerplug"
            }
        }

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
    /// Charge depuis le réseau en heures creuses (simulation seulement).
    var gridCharging = false
    var gridChargeTarget = 80.0

    /// Réglages neutres (situation actuelle) au même horizon.
    var neutral: ScenarioSettings {
        var neutral = ScenarioSettings()
        neutral.horizonHours = horizonHours
        return neutral
    }

    /// Le scénario diffère de la situation actuelle (l'horizon n'est pas une
    /// hypothèse, le niveau visé non plus tant que la charge réseau est coupée).
    var isModified: Bool {
        var compared = self
        if !compared.gridCharging { compared.gridChargeTarget = neutral.gridChargeTarget }
        return compared != neutral
    }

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

    /// Charge en heures creuses du scénario : nil sans l'option, sans heures
    /// creuses configurées ou sans plafond de charge AC connu.
    func gridCharging(tariff: Tariff, current: CurrentBattery) -> EnergyForecast.GridCharging? {
        guard gridCharging, tariff.hasOffPeak, let watts = current.inputLimit else { return nil }
        return EnergyForecast.GridCharging(tariff: tariff, targetLevel: gridChargeTarget, watts: watts)
    }

    func battery(current: CurrentBattery) -> EnergyForecast.Battery {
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
    /// Coût de l'énergie prise au réseau (maison et charge de la batterie),
    /// au prix de l'heure de chaque pas.
    let gridCost: Double

    static func pair(inputs: ProjectionInputs, settings: ScenarioSettings, tariff: Tariff) -> Pair? {
        guard let current = inputs.current, let calibration = inputs.calibration, inputs.hasConsumption,
              let solar = inputs.solar[settings.sky], !solar.isEmpty
        else { return nil }
        let calendar = Calendar.current
        let profile = inputs.loadProfile
        let base: (Date) -> Double? = { EnergyForecast.value(of: profile, at: $0, calendar: calendar) }
        var hypotheses = settings.scenario(start: inputs.start)
        hypotheses.gridCharging = settings.gridCharging(tariff: tariff, current: current)
        let scenario = make(solar: hypotheses.solar(solar), load: hypotheses.load(base, shape: inputs.loadShape),
                            battery: settings.battery(current: current), gridCharging: hypotheses.gridCharging,
                            calibration: calibration, tariff: tariff, calendar: calendar, inputs: inputs)
        // Référence : prévision météo et réglages actuels. Sans météo, il n'y
        // a pas de référence à comparer : le scénario sert de référence.
        let forecast = inputs.solar[.forecast] ?? []
        let reference = forecast.isEmpty
            ? scenario
            : make(solar: forecast, load: base, battery: settings.neutral.battery(current: current),
                   gridCharging: nil, calibration: calibration, tariff: tariff, calendar: calendar,
                   inputs: inputs)
        return Pair(scenario: scenario, reference: reference)
    }

    private static func make(solar: [SolarForecast.Point], load: @escaping (Date) -> Double?,
                             battery: EnergyForecast.Battery, gridCharging: EnergyForecast.GridCharging?,
                             calibration: EnergyForecast.Calibration, tariff: Tariff, calendar: Calendar,
                             inputs: ProjectionInputs) -> Outcome {
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: solar, load: load,
                                            gridCharging: gridCharging, calendar: calendar)
        let summary = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: inputs.start, load: load)
        let levels = [ChartPoint(date: inputs.start, value: battery.level)]
            + steps.map { ChartPoint(date: $0.date.addingTimeInterval(900), value: $0.level) }
        return Outcome(steps: steps, balance: EnergyForecast.balance(steps),
                       storage: Storage(summary: summary, floor: battery.floor, ceiling: battery.ceiling,
                                        levels: levels, truncated: summary.simulatedUntil < inputs.end),
                       gridCost: tariff.cost(steps.map { ($0.date, $0.gridImportWatts) }, calendar: calendar))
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
