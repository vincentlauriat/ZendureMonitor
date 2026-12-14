import Charts
import SwiftUI
import ZendureCore

/// Rubrique « Projections » : les 24 prochaines heures, en deux temps.
///
/// - Production et consommation : le solaire prévu (ciel clair × nébulosité)
///   face à la consommation type (moyenne des 7 derniers jours mesurés).
/// - Stockage : ce que ce bilan fait de la batterie, dit en heures — fin de
///   l'autonomie, batterie pleine, réserve en heures de consommation, réseau.
///
/// Tout est calculé hors de `body` : une fois par minute, à l'arrivée de la
/// météo et quand les jours mesurés sont chargés.
struct ProjectionsView: View {
    @EnvironmentObject private var monitor: Monitor
    @StateObject private var weather = WeatherService()
    @AppStorage("sunLatitude") private var latitude: Double = 0
    @AppStorage("sunLongitude") private var longitude: Double = 0
    @State private var recentDays: [DayCurves] = []
    @State private var projection: Projection?
    @State private var hover = HoverState()

    /// Jours de mesure pris pour le profil de consommation et la calibration.
    private static let recentDayCount = 7
    private static let horizon: TimeInterval = 24 * 3600

    private struct Projection {
        let start: Date
        let end: Date
        let hasSite: Bool
        let hasPanelArrays: Bool
        /// kW, au quart d'heure.
        let solar: [ChartPoint]
        let consumption: [ChartPoint]
        let solarWh: Double
        let consumptionWh: Double
        let storage: StorageProjection?
        let storageGap: StorageGap?
    }

    private struct StorageProjection {
        let summary: EnergyForecast.Storage
        let level: Double
        let floor: Double
        let ceiling: Double
        let calibration: EnergyForecast.Calibration
        let calibrated: Bool
        /// Niveau projeté (%).
        let levels: [ChartPoint]
        /// La simulation s'arrête avant la fin de l'horizon.
        let truncated: Bool
    }

    private enum StorageGap {
        case noSolar, batteryUnknown, notCalibrated, noConsumption
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let projection {
                    flowsCard(projection)
                    storageCard(projection)
                    methodNote(projection)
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
            recentDays = await loadRecentDays(before: monitor.todayCurves.day)
            refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                refresh()
            }
        }
        .onChange(of: weather.weather) { refresh() }
    }

    // MARK: - Calcul

    private func loadRecentDays(before day: String) async -> [DayCurves] {
        var result: [DayCurves] = []
        var key = day
        for _ in 0..<Self.recentDayCount {
            guard let date = Monitor.date(fromDayKey: key),
                  let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) else { break }
            key = Monitor.dayKey(previous)
            // Courbes du collecteur 24/7 : elles comblent les nuits où le Mac dormait.
            await monitor.loadServerCurves(day: key)
            if let curves = await monitor.loadDayCurves(for: key) { result.append(curves) }
        }
        return result
    }

    private func refresh() {
        let calendar = Calendar.current
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let end = start.addingTimeInterval(Self.horizon)
        let arrays = PanelArrayStore.load()
        let hasSite = latitude != 0 || longitude != 0
        let solarCurve = hasSite
            ? SolarForecast.curve(arrays: arrays, latitude: latitude, longitude: longitude, from: start,
                                  hours: Self.horizon / 3600, cloudCover: weather.weather?.hourlyCloud ?? [])
            : []

        // Charge de la maison type, lue à l'heure du jour de chaque date.
        let loadProfile = EnergyForecast.loadProfile(recentDays)
        let load: (Date) -> Double? = { EnergyForecast.value(of: loadProfile, at: $0, calendar: calendar) }
        let consumption = stride(from: start, to: end, by: 900).compactMap { date in
            load(date).map { ChartPoint(date: date, value: $0 / 1000) }
        }

        var storage: StorageProjection?
        var gap: StorageGap?
        let state = monitor.state
        if solarCurve.isEmpty {
            gap = .noSolar
        } else if consumption.isEmpty {
            gap = .noConsumption
        } else if let level = state?.electricLevel, let floor = state?.socMin, let ceiling = state?.socMax {
            let learnt = EnergyForecast.calibrate(recentDays + [monitor.todayCurves])
            if let calibration = learnt
                ?? state?.batteryCapacityWh.map(EnergyForecast.Calibration.init(capacityWh:)) {
                let battery = EnergyForecast.Battery(level: level, floor: floor, ceiling: ceiling,
                                                     outputLimit: state?.outputLimit)
                let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                                    solar: solarCurve, load: load)
                let summary = EnergyForecast.storage(steps: steps, battery: battery,
                                                     calibration: calibration, start: start, load: load)
                storage = StorageProjection(
                    summary: summary, level: level, floor: floor, ceiling: ceiling,
                    calibration: calibration, calibrated: learnt != nil,
                    levels: [ChartPoint(date: start, value: level)]
                        + steps.map { ChartPoint(date: $0.date.addingTimeInterval(900), value: $0.level) },
                    truncated: summary.simulatedUntil < end)
            } else {
                gap = .notCalibrated
            }
        } else {
            gap = .batteryUnknown
        }

        projection = Projection(
            start: start, end: end, hasSite: hasSite, hasPanelArrays: !arrays.isEmpty,
            solar: solarCurve.map { ChartPoint(date: $0.date, value: $0.watts / 1000) },
            consumption: consumption,
            solarWh: SolarForecast.energyWh(solarCurve),
            consumptionWh: consumption.reduce(0) { $0 + $1.value * 1000 * 0.25 },
            storage: storage, storageGap: gap)
    }

    // MARK: - Production et consommation

    private func flowsCard(_ projection: Projection) -> some View {
        MetricCard(title: "Production et consommation", systemImage: "arrow.left.arrow.right") {
            VStack(alignment: .leading, spacing: 10) {
                if !projection.hasSite {
                    Text("Renseignez la position de l'installation (Réglages → Installation) pour obtenir une prévision.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !projection.hasPanelArrays {
                    Text("Renseignez vos champs de panneaux (Réglages → Installation) pour obtenir une prévision.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if projection.solar.isEmpty {
                    HStack(spacing: 6) {
                        if weather.lastError == nil { ProgressView().controlSize(.small) }
                        Group {
                            if let error = weather.lastError {
                                Text("Prévision météo indisponible : \(error)")
                            } else {
                                Text("Chargement de la prévision météo…")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !projection.solar.isEmpty || !projection.consumption.isEmpty {
                    let balance = projection.solarWh - projection.consumptionWh
                    HStack(alignment: .firstTextBaseline) {
                        if !projection.solar.isEmpty {
                            figure("Production prévue", Format.kilowattHours(projection.solarWh))
                        }
                        Spacer()
                        if !projection.consumption.isEmpty {
                            figure("Consommation type", Format.kilowattHours(projection.consumptionWh),
                                   alignment: .center)
                        }
                        Spacer()
                        if !projection.solar.isEmpty, !projection.consumption.isEmpty {
                            figure(balance >= 0 ? "Surplus" : "Déficit",
                                   Format.kilowattHours(abs(balance)), alignment: .trailing)
                        }
                    }
                    ProjectionChart(
                        series: [
                            .init(name: String(localized: "Solaire prévu"), color: EnergyPalette.solar,
                                  points: projection.solar, filled: true),
                            .init(name: String(localized: "Consommation type"), color: EnergyPalette.home,
                                  points: projection.consumption, filled: false),
                        ],
                        domain: projection.start...projection.end, unit: "kW",
                        title: String(localized: "Production et consommation prévues"), hover: hover)
                        .equatable()
                    HStack(spacing: 14) {
                        legend("Solaire prévu (ciel clair × nébulosité Open-Meteo)", color: EnergyPalette.solar)
                        legend("Consommation type (moyenne des 7 derniers jours)", color: EnergyPalette.home)
                    }
                }
            }
        }
    }

    // MARK: - Stockage

    private func storageCard(_ projection: Projection) -> some View {
        MetricCard(title: "Stockage", systemImage: "battery.75percent") {
            VStack(alignment: .leading, spacing: 14) {
                if let storage = projection.storage {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                        GridRow {
                            autonomyTile(storage, start: projection.start)
                            fullTile(storage, start: projection.start)
                        }
                        GridRow {
                            reserveTile(storage)
                            gridTile(storage, start: projection.start)
                        }
                    }
                    ProjectionChart(
                        series: [.init(name: String(localized: "Niveau projeté"), color: EnergyPalette.battery,
                                       points: storage.levels, filled: true)],
                        domain: projection.start...projection.end, unit: "%", fixedDomain: 0...100,
                        rules: [.init(value: storage.floor, label: String(localized: "Réserve")),
                                .init(value: storage.ceiling, label: String(localized: "Plafond"))],
                        title: String(localized: "Niveau de batterie projeté"), hover: hover)
                        .equatable()
                } else {
                    Group {
                        switch projection.storageGap {
                        case .noSolar:
                            Text("La projection du stockage attend la prévision solaire.")
                        case .noConsumption:
                            Text("La projection du stockage attend quelques jours de mesures de consommation.")
                        case .batteryUnknown:
                            Text("Le niveau ou les limites de la batterie ne sont pas encore connus.")
                        case .notCalibrated, nil:
                            Text("Il faut quelques jours de mesures de la batterie pour calibrer la projection.")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func autonomyTile(_ storage: StorageProjection, start: Date) -> some View {
        let summary = storage.summary
        let until = summary.simulatedUntil
        return tile("Autonomie", systemImage: "hourglass") {
            if summary.startsAtReserve {
                Text("Réserve atteinte")
            } else if let date = summary.reserveReachedAt {
                Text("jusqu'à \(Self.clock(date, from: start))")
            } else if storage.truncated {
                Text("au moins jusqu'à \(Self.clock(until, from: start))")
            } else {
                Text("plus de 24 h")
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
        }
    }

    private func fullTile(_ storage: StorageProjection, start: Date) -> some View {
        let summary = storage.summary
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
                Text("Le soleil des 24 prochaines heures ne suffit pas à la remplir.")
            } else {
                Text("Plafond de charge : \(Int(storage.ceiling.rounded())) %")
            }
        }
    }

    private func reserveTile(_ storage: StorageProjection) -> some View {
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

    private func gridTile(_ storage: StorageProjection, start: Date) -> some View {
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

    private func methodNote(_ projection: Projection) -> some View {
        Group {
            if let storage = projection.storage, storage.calibrated {
                Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie, calibrée sur vos mesures (\(Int(storage.calibration.whPerPointDischarging.rounded())) Wh par point de niveau en décharge, \(Int(storage.calibration.whPerPointCharging.rounded())) en charge). La charge depuis le réseau sous la réserve n'est pas modélisée.")
            } else {
                Text("Estimation au quart d'heure : la batterie charge le surplus solaire et couvre le déficit dans la limite de sortie. La charge depuis le réseau sous la réserve n'est pas modélisée.")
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

    /// « 07:15 », « 07:15 demain » quand la date tombe un autre jour que `start`.
    static func clock(_ date: Date, from start: Date) -> String {
        let time = HourLabel.text(date)
        return Calendar.current.isDate(date, inSameDayAs: start) ? time : String(localized: "\(time) demain")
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

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.series == rhs.series && lhs.domain == rhs.domain && lhs.unit == rhs.unit
            && lhs.fixedDomain == rhs.fixedDomain && lhs.rules == rhs.rules
            && lhs.title == rhs.title && lhs.hover === rhs.hover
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
        .chartXAxis { DayChartLayout.hourAxis() }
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
