import Charts
import SwiftUI
import ZendureCore

/// Vue « Jour » de la fenêtre Historique : les courbes 5 min enregistrées par
/// l'app (batterie, niveau, consommation, réseau) et la prévision solaire 24 h.
///
/// Les tranches sans mesure (Mac en veille) sont des coupures de la courbe,
/// jamais des zéros : on montre ce qui a été mesuré, pas une interpolation.
struct DayCurvesView: View {
    @EnvironmentObject private var monitor: Monitor
    @StateObject private var weather = WeatherService()
    @AppStorage("sunLatitude") private var latitude: Double = 0
    @AppStorage("sunLongitude") private var longitude: Double = 0
    /// Jour affiché (`yyyy-MM-dd`) — nil = aujourd'hui.
    @State private var selectedDay: String?
    @AppStorage("measuresScale") private var scale: Scale = .day
    /// Jour demandé par un lien `zendure-monitor://history/day?date=`.
    @ObservedObject private var navigation = HistoryNavigation.shared
    /// Un jour de la période affichée en Semaine / Mois / Année.
    @State private var periodAnchor = Date.now
    @State private var showsDatePicker = false
    /// Heure survolée, partagée par toutes les courbes du jour : la même
    /// heure se lit sur chaque carte pour rapprocher les flux.
    @State private var hoverDate: Date?
    /// Courbes chargées hors de `body` (EnergyStore), avec le jour concerné :
    /// rien n'est affiché pour un jour tant que ses courbes ne sont pas là.
    @State private var loaded: LoadedDay?
    /// Jours mesurés pour la navigation, gardés d'un jour à l'autre.
    @State private var curveDays: [String] = []

    private struct LoadedDay {
        let day: String
        let curves: DayCurves?
        /// La veille, pour l'écart de consommation.
        let previous: DayCurves?
    }

    enum Scale: String, CaseIterable {
        case day, week, month, year
    }

    private let batteryColor = EnergyPalette.battery
    /// Le niveau de charge est une mesure de la batterie : même teinte.
    private let socColor = EnergyPalette.battery
    private let homeColor = EnergyPalette.home
    private let gridColor = EnergyPalette.grid
    private let solarColor = EnergyPalette.solar

    private var today: String { monitor.todayCurves.day }
    private var day: String { selectedDay ?? today }
    private var isLoaded: Bool { loaded?.day == day }
    private var curves: DayCurves? { isLoaded ? loaded?.curves : nil }
    private var isToday: Bool { day == today }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Période", selection: $scale) {
                Text("Jour").tag(Scale.day)
                Text("Semaine").tag(Scale.week)
                Text("Mois").tag(Scale.month)
                Text("Année").tag(Scale.year)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 340)
            .frame(maxWidth: .infinity)

            switch scale {
            case .day: dayContent
            case .week: PeriodTotalsView(kind: .week, anchor: $periodAnchor)
            case .month: PeriodTotalsView(kind: .month, anchor: $periodAnchor)
            case .year: PeriodTotalsView(kind: .year, anchor: $periodAnchor)
            }
        }
        .task(id: "\(latitude),\(longitude)") {
            weather.refresh(latitude: latitude, longitude: longitude)
        }
        .onAppear(perform: applyPendingDay)
        .onChange(of: navigation.pendingDay) { applyPendingDay() }
    }

    private func applyPendingDay() {
        guard let pending = navigation.pendingDay else { return }
        selectedDay = pending == today ? nil : pending
        navigation.pendingDay = nil
    }

    private var dayContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            dayNavigator
            if isToday {
                forecastCard
            } else if let curves, !curves.solar.isEmpty {
                solarCard(curves)
            }
            if !isLoaded {
                EmptyView()
            } else if let curves, !curves.home.isEmpty || !curves.battery.isEmpty {
                batteryCard(curves)
                socCard(curves)
                consumptionCard(curves)
                gridCard(curves)
            } else {
                Text("Aucune mesure enregistrée ce jour-là : les courbes se remplissent quand l'app tourne.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 24)
            }
            Group {
                if monitor.historyServer.isEmpty {
                    Text("Courbes enregistrées par Zendure Monitor, en moyenne par tranche de 5 min. Les interruptions correspondent aux périodes où le Mac ne mesurait pas.")
                } else {
                    Text("Courbes enregistrées par Zendure Monitor et le collecteur 24/7, en moyenne par tranche de 5 min. Les interruptions correspondent aux périodes où ni l'un ni l'autre ne mesurait.")
                }
            }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: day) {
            hoverDate = nil
            await monitor.loadServerCurves(day: day)
        }
        .task(id: "\(day)|\(monitor.energyRevision)") {
            await reload()
        }
    }

    /// Charge les courbes du jour affiché, de la veille et la liste des jours
    /// mesurés — appelé à chaque changement de jour ou de données d'énergie.
    private func reload() async {
        let day = self.day
        let curves = await monitor.loadDayCurves(for: day)
        var previous: DayCurves?
        if let previousDay = Self.previousDay(day) {
            previous = await monitor.loadDayCurves(for: previousDay)
        }
        let days = await monitor.loadCurveDays()
        guard !Task.isCancelled else { return }
        loaded = LoadedDay(day: day, curves: curves, previous: previous)
        curveDays = days
    }

    // MARK: - Navigation

    private var dayNavigator: some View {
        // Voisins par comparaison, pas par position : un jour choisi au
        // calendrier peut ne pas figurer dans la liste des jours mesurés.
        let days = curveDays
        let previous = days.last { $0 < day }
        let next = days.first { $0 > day && $0 <= today }
        return HStack {
            Button {
                if let previous { selectedDay = previous }
            } label: { Image(systemName: "chevron.left") }
            .disabled(previous == nil)
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .help("Jour mesuré précédent")
            .accessibilityLabel(Text("Jour mesuré précédent"))

            Spacer()
            Button {
                showsDatePicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text(Self.title(for: day, isToday: isToday))
                        .font(.headline)
                        .monospacedDigit()
                    Image(systemName: "calendar")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .help("Choisir une date")
            .popover(isPresented: $showsDatePicker, arrowEdge: .bottom) {
                datePicker(firstDay: days.first)
            }
            Spacer()

            Button {
                if let next { selectedDay = next == today ? nil : next }
            } label: { Image(systemName: "chevron.right") }
            .disabled(next == nil)
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .help("Jour mesuré suivant")
            .accessibilityLabel(Text("Jour mesuré suivant"))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func datePicker(firstDay: String?) -> some View {
        let now = Date.now
        let first = firstDay.flatMap(Monitor.date(fromDayKey:)) ?? now
        let selection = Binding<Date>(
            get: { Monitor.date(fromDayKey: day) ?? now },
            set: { date in
                let key = Monitor.dayKey(date)
                selectedDay = key == today ? nil : key
                showsDatePicker = false
            })
        return DatePicker("Date", selection: selection, in: min(first, now)...now,
                          displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding(12)
    }

    // MARK: - Cartes

    private func solarCard(_ curves: DayCurves) -> some View {
        MetricCard(title: "Production solaire", systemImage: "sun.max.fill") {
            VStack(alignment: .leading, spacing: 10) {
                total("Production", Format.kilowattHours(curves.solarWh))
                DayCurveChart(day: day, runs: Self.runs(curves.solar.means, scale: 1 / 1000),
                              title: String(localized: "Production solaire"),
                              color: solarColor, unit: "kW", hover: $hoverDate)
            }
        }
    }

    private func batteryCard(_ curves: DayCurves) -> some View {
        MetricCard(title: "Batterie", systemImage: "battery.75percent") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    total("Chargé", Format.kilowattHours(curves.chargedWh))
                    Spacer()
                    total("Déchargé", Format.kilowattHours(curves.dischargedWh), alignment: .trailing)
                }
                // Stockée décharge > 0 ; affichée charge en haut, décharge en bas.
                DayCurveChart(day: day, runs: Self.runs(curves.battery.means, scale: -1 / 1000),
                              title: String(localized: "Batterie : charge au-dessus de zéro, décharge en dessous"),
                              color: batteryColor, unit: "kW", signedAxis: true, hover: $hoverDate)
                HStack {
                    Text("↑ charge").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text("↓ décharge").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func socCard(_ curves: DayCurves) -> some View {
        let levels = curves.soc.means.compactMap { $0 }
        // Énergie stockée : capacité actuelle des packs, connue quand tous
        // les modèles sont reconnus (voir BatteryPack).
        let capacity = monitor.state?.batteryCapacityWh
        func stored(_ percent: Double) -> String? {
            capacity.map { Format.kilowattHours(BatteryPack.storedWh(percent: percent, capacityWh: $0)) }
        }
        return MetricCard(title: "Niveau de batterie", systemImage: "gauge.with.dots.needle.50percent") {
            VStack(alignment: .leading, spacing: 10) {
                if let low = levels.min(), let high = levels.max() {
                    HStack(alignment: .firstTextBaseline) {
                        total("Minimum", "\(Int(low.rounded())) %", detail: stored(low))
                        Spacer()
                        total("Maximum", "\(Int(high.rounded())) %", detail: stored(high), alignment: .trailing)
                    }
                }
                DayCurveChart(day: day, runs: Self.runs(curves.soc.means),
                              title: String(localized: "Niveau de batterie"),
                              color: socColor, unit: "%", fixedDomain: 0...100,
                              secondaryValue: { stored($0) }, hover: $hoverDate)
            }
        }
    }

    private func consumptionCard(_ curves: DayCurves) -> some View {
        let yesterday = isLoaded ? loaded?.previous : nil
        let change: Double? = yesterday.flatMap { previous in
            previous.homeWh >= 100 ? (curves.homeWh - previous.homeWh) / previous.homeWh : nil
        }
        return MetricCard(title: "Consommation", systemImage: "house.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    total("Consommation totale", Format.kilowattHours(curves.homeWh))
                    if let change {
                        Text("\(change < 0 ? "↓" : "↑") \(Int((change * 100).rounded())) %")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                            .help("Écart avec la veille")
                    }
                }
                DayCurveChart(day: day, runs: Self.runs(curves.home.means, scale: 1 / 1000),
                              title: String(localized: "Consommation"),
                              color: homeColor, unit: "kW", hover: $hoverDate)
            }
        }
    }

    private func gridCard(_ curves: DayCurves) -> some View {
        MetricCard(title: "Réseau", systemImage: "bolt.horizontal.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if curves.grid.isEmpty {
                    Group {
                        if monitor.ctConfigured {
                            Text("Aucune mesure du Smart CT ce jour-là (compteur injoignable, par exemple en mode Cloud loin de chez vous).")
                        } else {
                            Text("Le soutirage réseau se mesure avec un Smart CT : configurez-le dans Réglages → Installation.")
                        }
                    }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    total("Du réseau", Format.kilowattHours(curves.gridToHomeWh))
                    DayCurveChart(day: day, runs: Self.runs(curves.grid.means),
                                  title: String(localized: "Réseau"),
                                  color: gridColor, unit: "W", hover: $hoverDate)
                    Text("Soutirage de la maison, hors charge secteur du SolarFlow.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var forecastCard: some View {
        let arrays = PanelArrayStore.load()
        let now = Date.now
        // Même échelle que les autres courbes du jour (0 h – 24 h) : la
        // prévision couvre toute la journée, la production réelle s'y
        // superpose jusqu'à maintenant. Le passé et l'avenir sont calculés
        // séparément : une météo sans les heures passées (cache d'une version
        // antérieure) n'efface pas la prévision à venir.
        let midnight = Monitor.date(fromDayKey: today) ?? Calendar.current.startOfDay(for: now)
        let nextMidnight = Calendar.current.date(byAdding: .day, value: 1, to: midnight)
            ?? midnight.addingTimeInterval(24 * 3600)
        let cloud = weather.weather?.hourlyCloud ?? []
        let past = SolarForecast.curve(arrays: arrays, latitude: latitude, longitude: longitude,
                                       from: midnight, hours: now.timeIntervalSince(midnight) / 3600,
                                       cloudCover: cloud)
        let upcoming = SolarForecast.curve(arrays: arrays, latitude: latitude, longitude: longitude,
                                           from: Self.quarterFloor(now),
                                           hours: nextMidnight.timeIntervalSince(Self.quarterFloor(now)) / 3600,
                                           cloudCover: cloud)
        let tomorrow = SolarForecast.curve(arrays: arrays, latitude: latitude, longitude: longitude,
                                           from: nextMidnight, hours: 24, cloudCover: cloud)
        let forecast = past + upcoming
        let measured = Self.measuredSolar(monitor.todayCurves, since: midnight)
        return MetricCard(title: "Prévision solaire", systemImage: "sun.max.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if latitude == 0 && longitude == 0 {
                    Text("Renseignez la position de l'installation (Réglages → Installation) pour obtenir une prévision.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if arrays.isEmpty {
                    Text("Renseignez vos champs de panneaux (Réglages → Installation) pour obtenir une prévision.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if forecast.isEmpty {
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
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        total("Produit aujourd'hui", Format.kilowattHours(monitor.todayCurves.solarWh))
                        Spacer()
                        total("Encore attendu aujourd'hui", Format.kilowattHours(SolarForecast.energyWh(upcoming)),
                              alignment: .center)
                        Spacer()
                        if !tomorrow.isEmpty {
                            total("Prévu demain", Format.kilowattHours(SolarForecast.energyWh(tomorrow)),
                                  alignment: .trailing)
                        }
                    }
                    ForecastChart(measured: measured, forecast: forecast, now: now,
                                  domain: midnight...nextMidnight,
                                  color: solarColor, hover: $hoverDate)
                    HStack(spacing: 14) {
                        legend("Mesuré", dashed: false)
                        legend("Prévu (ciel clair × nébulosité Open-Meteo)", dashed: true)
                    }
                }
            }
        }
    }

    // MARK: - Éléments

    private func total(_ label: LocalizedStringKey, _ value: String, detail: String? = nil,
                       alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if let detail {
                    Text(verbatim: detail)
                        .font(.system(.title3, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func legend(_ label: LocalizedStringKey, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule()
                .stroke(solarColor, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 3] : []))
                .frame(width: 18, height: 2)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - Données (pur)

    /// Tranches contiguës mesurées, en points datés : une coupure par trou.
    static func runs(_ means: [Double?], scale: Double = 1) -> [[Double?]] {
        // Conservé sous forme de tableau aligné sur les tranches : le graphe
        // retrouve l'heure par l'indice.
        var result: [[Double?]] = []
        var current = [Double?](repeating: nil, count: means.count)
        var hasValue = false
        for (index, value) in means.enumerated() {
            if let value {
                current[index] = value * scale
                hasValue = true
            } else if hasValue {
                result.append(current)
                current = [Double?](repeating: nil, count: means.count)
                hasValue = false
            }
        }
        if hasValue { result.append(current) }
        return result
    }

    /// Production mesurée aujourd'hui, depuis `start`, en points datés.
    private static func measuredSolar(_ curves: DayCurves, since start: Date) -> [SolarForecast.Point] {
        guard let midnight = Monitor.date(fromDayKey: curves.day) else { return [] }
        return curves.solar.means.enumerated().compactMap { index, value in
            guard let value else { return nil }
            let date = midnight.addingTimeInterval(Double(index * DayCurves.bucketMinutes * 60))
            return date >= start ? SolarForecast.Point(date: date, watts: value) : nil
        }
    }

    private static func quarterFloor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 900).rounded(.down) * 900)
    }

    private static func previousDay(_ key: String) -> String? {
        guard let date = Monitor.date(fromDayKey: key),
              let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) else { return nil }
        return Monitor.dayKey(previous)
    }

    private static func title(for key: String, isToday: Bool) -> String {
        guard let date = Monitor.date(fromDayKey: key) else { return key }
        let text = date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        return isToday ? String(localized: "Aujourd'hui — \(text)") : text
    }
}

/// Courbe d'une journée sur 24 h : ligne fine + remplissage en dégradé,
/// grille en pointillés, axe des valeurs à droite.
struct DayCurveChart: View {
    let day: String
    /// Une entrée par segment mesuré, alignée sur les 288 tranches.
    let runs: [[Double?]]
    /// Titre lu par VoiceOver (description du graphique).
    let title: String
    let color: Color
    let unit: String
    var signedAxis = false
    var fixedDomain: ClosedRange<Double>?
    /// Seconde lecture de la valeur survolée (« 78 % · 8,24 kWh »), si connue.
    var secondaryValue: (Double) -> String? = { _ in nil }
    @Binding var hover: Date?

    private var midnight: Date { Monitor.date(fromDayKey: day) ?? Calendar.current.startOfDay(for: .now) }

    private struct Point: Identifiable {
        let id: Int
        let run: Int
        let date: Date
        let value: Double
    }

    private var points: [Point] {
        runs.enumerated().flatMap { run, values in
            values.enumerated().compactMap { index, value in
                value.map {
                    Point(id: run * 10_000 + index, run: run,
                          date: midnight.addingTimeInterval(Double(index * DayCurves.bucketMinutes * 60)),
                          value: $0)
                }
            }
        }
    }

    var body: some View {
        let points = points
        Chart(points) { point in
            AreaMark(
                x: .value("Heure", point.date),
                yStart: .value("Zéro", 0),
                yEnd: .value(unit, point.value),
                series: .value("Segment", point.run)
            )
            .foregroundStyle(LinearGradient(
                colors: [color.opacity(0.28), color.opacity(0.04)],
                startPoint: .top, endPoint: .bottom))
            LineMark(
                x: .value("Heure", point.date),
                y: .value(unit, point.value),
                series: .value("Segment", point.run)
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.5))
            if signedAxis {
                RuleMark(y: .value("Zéro", 0))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
            }
            if let hover, let shown = DayChartLayout.clamp(hover, to: domain) {
                RuleMark(x: .value("Heure", shown))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 2,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        DayChartLayout.callout(time: shown, value: valueText(at: shown))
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
        .modifier(OptionalYDomain(domain: fixedDomain))
        .modifier(SharedHover(hover: $hover))
        .frame(height: DayChartLayout.height)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, xTitle: String(localized: "Heure"), unit: unit,
            series: [.init(name: title, points: points.map { (HourLabel.text($0.date), $0.value) })]))
    }

    private var domain: ClosedRange<Date> { midnight...midnight.addingTimeInterval(24 * 3600) }

    /// Valeur de la tranche de 5 min survolée, « — » quand elle n'a pas été mesurée.
    private func valueText(at date: Date) -> String {
        let bucket = Int(date.timeIntervalSince(midnight)) / (DayCurves.bucketMinutes * 60)
        guard bucket >= 0, bucket < DayCurves.bucketCount,
              let value = runs.lazy.compactMap({ $0[bucket] }).first else { return "—" }
        let main = "\(Self.format(value)) \(unit)"
        return secondaryValue(value).map { "\(main) · \($0)" } ?? main
    }

    private static func format(_ value: Double) -> String {
        let magnitude = abs(value)
        return magnitude < 10 && magnitude != magnitude.rounded()
            ? value.formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(0)))
    }
}

private struct OptionalYDomain: ViewModifier {
    let domain: ClosedRange<Double>?
    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content
        }
    }
}

/// Prévision en pointillés sur toute la fenêtre, production mesurée en trait
/// plein superposée jusqu'à « maintenant » : l'écart se lit directement.
private struct ForecastChart: View {
    let measured: [SolarForecast.Point]
    let forecast: [SolarForecast.Point]
    let now: Date
    let domain: ClosedRange<Date>
    let color: Color
    @Binding var hover: Date?

    private struct Point: Identifiable {
        let id: String
        let series: String
        let date: Date
        let kw: Double
    }

    var body: some View {
        let points = measured.map { Point(id: "m\($0.date.timeIntervalSince1970)", series: "measured",
                                          date: $0.date, kw: $0.watts / 1000) }
            + forecast.map { Point(id: "f\($0.date.timeIntervalSince1970)", series: "forecast",
                                   date: $0.date, kw: $0.watts / 1000) }
        Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Heure", point.date),
                    yStart: .value("Zéro", 0),
                    yEnd: .value("kW", point.kw),
                    series: .value("Série", point.series)
                )
                .foregroundStyle(LinearGradient(
                    colors: [color.opacity(point.series == "measured" ? 0.28 : 0.14), color.opacity(0.02)],
                    startPoint: .top, endPoint: .bottom))
                LineMark(
                    x: .value("Heure", point.date),
                    y: .value("kW", point.kw),
                    series: .value("Série", point.series)
                )
                // Prévision : même teinte pleine (contraste ≥ 3:1), en
                // pointillés et sur un remplissage plus pâle.
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: point.series == "forecast" ? [3, 3] : []))
            }
            RuleMark(x: .value("Maintenant", now))
                .foregroundStyle(Color.primary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1))
                // Tenue dans la zone du graphique : au-dessus, elle mordait
                // sur les totaux de la carte (« Encore attendu aujourd'hui »).
                .annotation(position: .top, alignment: .center, spacing: 2,
                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                    Text("Maintenant")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.teal, in: Capsule())
                }
            if let hover, let shown = DayChartLayout.clamp(hover, to: domain) {
                RuleMark(x: .value("Heure", shown))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 2,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        DayChartLayout.callout(time: shown, value: valueText(at: shown))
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
                        DayChartLayout.yLabel("\(number.formatted(.number.precision(.fractionLength(0...1)))) kW")
                    }
                }
            }
        }
        .modifier(SharedHover(hover: $hover))
        .frame(height: DayChartLayout.height)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: String(localized: "Prévision solaire"), xTitle: String(localized: "Heure"), unit: "kW",
            series: [
                .init(name: String(localized: "Mesuré"),
                      points: measured.map { (HourLabel.text($0.date), $0.watts / 1000) }),
                .init(name: String(localized: "Prévu"),
                      points: forecast.map { (HourLabel.text($0.date), $0.watts / 1000) }),
            ]))
    }

    /// Mesuré (si disponible à cette heure) et prévu, au quart d'heure le plus proche.
    private func valueText(at date: Date) -> String {
        func nearest(_ points: [SolarForecast.Point], within seconds: TimeInterval) -> Double? {
            points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                .flatMap { abs($0.date.timeIntervalSince(date)) <= seconds ? $0.watts / 1000 : nil }
        }
        let kw = { (value: Double) in "\(value.formatted(.number.precision(.fractionLength(1)))) kW" }
        let forecastText = nearest(forecast, within: 900).map(kw) ?? "—"
        if let measured = nearest(measured, within: 300) {
            return String(localized: "mesuré \(kw(measured)) · prévu \(forecastText)")
        }
        return String(localized: "prévu \(forecastText)")
    }
}

/// Mise en page commune des courbes du jour : même hauteur, mêmes graduations
/// horaires et libellés de l'axe des valeurs de largeur fixe, pour que les
/// zones de tracé — et donc les heures — tombent au même endroit sur chaque
/// carte.
private enum DayChartLayout {
    static let height: CGFloat = 180
    static let yLabelWidth: CGFloat = 54

    static func yLabel(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: yLabelWidth, alignment: .trailing)
    }

    static func hourAxis() -> some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: 3)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
            AxisValueLabel {
                if let date = value.as(Date.self) {
                    // Libellé posé tel quel (fixedSize) : le format par
                    // défaut de Charts tronquait « 00:00 » en « 00:0 ».
                    Text(HourLabel.text(date)).fixedSize()
                }
            }
        }
    }

    /// Heure survolée ramenée à la tranche de 5 min, nil hors de la journée.
    static func clamp(_ date: Date, to domain: ClosedRange<Date>) -> Date? {
        guard domain.contains(date) else { return nil }
        let step = TimeInterval(DayCurves.bucketMinutes * 60)
        let offset = (date.timeIntervalSince(domain.lowerBound) / step).rounded(.down) * step
        return domain.lowerBound.addingTimeInterval(offset)
    }

    static func callout(time: Date, value: String) -> some View {
        Text("\(HourLabel.text(time)) · \(value)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
    }
}

/// Survol partagé : la position de la souris sur une courbe devient l'heure
/// affichée par toutes les courbes du jour.
private struct SharedHover: ViewModifier {
    @Binding var hover: Date?

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plot = proxy.plotFrame else { return }
                            let x = location.x - geometry[plot].origin.x
                            hover = proxy.value(atX: x, as: Date.self)
                        case .ended:
                            hover = nil
                        }
                    }
            }
        }
    }
}

/// « HH:mm » en 24 h, quelle que soit la locale.
private enum HourLabel {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func text(_ date: Date) -> String { formatter.string(from: date) }
}
