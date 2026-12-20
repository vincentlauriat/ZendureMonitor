import Charts
import Observation
import SwiftUI
import ZendureCore

/// Vue « Jour » de la fenêtre Historique : les courbes 5 min enregistrées par
/// l'app (solaire, batterie, niveau, consommation, réseau). Aujourd'hui,
/// chaque carte prolonge le mesuré par sa prévision en pointillés jusqu'à
/// minuit (situation actuelle, sans hypothèse) ; les scénarios sont dans la
/// rubrique Projections.
///
/// Les tranches sans mesure (Mac en veille) sont des coupures de la courbe,
/// jamais des zéros : on montre ce qui a été mesuré, pas une interpolation.
///
/// Fluidité du défilement : l'heure survolée vit dans un `HoverState` que
/// seule la couche de survol lit — en faisant défiler l'écran, le contenu
/// glisse sous le pointeur et l'heure survolée change à chaque image : elle ne
/// doit pas reconstruire les graphes.
struct DayCurvesView: View {
    @EnvironmentObject private var monitor: Monitor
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
    @State private var hover = HoverState()
    /// Courbes chargées hors de `body` (EnergyStore), avec le jour concerné :
    /// rien n'est affiché pour un jour tant que ses courbes ne sont pas là.
    @State private var loaded: LoadedDay?
    /// Jours mesurés pour la navigation, gardés d'un jour à l'autre.
    @State private var curveDays: [String] = []
    /// Prévision du jour : calculée hors de `body` par le service de projection.
    @EnvironmentObject private var projections: ProjectionService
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
                todaySolarCard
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
                selfSufficiencyCard(curves)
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
            hover.date = nil
            await monitor.loadServerCurves(day: day)
        }
        .task(id: day) {
            // Prévision fraîche à l'ouverture du jour en cours (le service ne recalcule que chaque minute).
            if isToday { projections.refresh() }
        }
        .task(id: "\(day)|\(monitor.energyRevision)") {
            await reload()
        }
    }

    private var forecast: TodayForecast? { projections.snapshot?.today }

    /// Prévision du jour visible seulement sur aujourd'hui.
    private var todayForecast: TodayForecast? { isToday ? forecast : nil }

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

            Button {
                let midnight = Monitor.date(fromDayKey: day) ?? .now
                MainNavigation.shared.showSun(at: isToday ? .now : midnight.addingTimeInterval(12 * 3600))
            } label: { Image(systemName: MainSection.sun.systemImage) }
            .help("Voir cette journée dans Soleil")
            .accessibilityLabel(Text("Voir cette journée dans Soleil"))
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
                              color: solarColor, unit: "kW", hover: hover)
                    .equatable()
            }
        }
    }

    /// Production solaire du jour : mesurée en trait plein, prévue en
    /// pointillés sur toute la journée — l'écart se lit directement.
    private var todaySolarCard: some View {
        let measured = curves.map { Self.runs($0.solar.means, scale: 1 / 1000) } ?? []
        return MetricCard(title: "Production solaire", systemImage: "sun.max.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    total("Produit aujourd'hui", Format.kilowattHours(curves?.solarWh ?? 0))
                    if let forecast, forecast.status == .ready {
                        Spacer()
                        total("Encore attendu aujourd'hui", Format.kilowattHours(forecast.upcomingSolarWh),
                              alignment: .center)
                        Spacer()
                        if let tomorrow = forecast.tomorrowSolarWh {
                            total("Prévu demain", Format.kilowattHours(tomorrow), alignment: .trailing)
                        }
                    }
                }
                DayCurveChart(day: day, runs: measured,
                              title: String(localized: "Production solaire"),
                              color: solarColor, unit: "kW",
                              forecast: todayForecast?.solar ?? [], now: todayForecast?.now, hover: hover)
                    .equatable()
                switch forecast?.status {
                case .ready:
                    legend(color: solarColor, forecast: "Prévu (ciel clair × nébulosité Open-Meteo)")
                case .noSite:
                    note("Renseignez la position de l'installation (Réglages → Installation) pour obtenir une prévision.")
                case .noPanelArrays:
                    note("Renseignez vos champs de panneaux (Réglages → Installation) pour obtenir une prévision.")
                case .weatherError(let error):
                    note("Prévision météo indisponible : \(error)")
                case .loadingWeather, nil:
                    note("Chargement de la prévision météo…")
                }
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
                              color: batteryColor, unit: "kW", signedAxis: true,
                              forecast: todayForecast?.battery ?? [], now: todayForecast?.now, hover: hover)
                    .equatable()
                simulationLegend(batteryColor)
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
                              capacityWh: capacity,
                              forecast: todayForecast?.level ?? [], now: todayForecast?.now, hover: hover)
                    .equatable()
                simulationLegend(socColor)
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
                              color: homeColor, unit: "kW",
                              forecast: todayForecast?.home ?? [], now: todayForecast?.now, hover: hover)
                    .equatable()
                simulationLegend(homeColor)
            }
        }
    }

    private func gridCard(_ curves: DayCurves) -> some View {
        MetricCard(title: "Réseau", systemImage: "bolt.horizontal.fill") {
            VStack(alignment: .leading, spacing: 10) {
                let gridForecast = todayForecast?.grid ?? []
                if !curves.grid.isEmpty || !gridForecast.isEmpty {
                    total("Du réseau", Format.kilowattHours(curves.gridToHomeWh))
                    DayCurveChart(day: day, runs: Self.runs(curves.grid.means),
                                  title: String(localized: "Réseau"),
                                  color: gridColor, unit: "W",
                                  forecast: gridForecast, now: todayForecast?.now, hover: hover)
                        .equatable()
                    simulationLegend(gridColor, measured: !curves.grid.isEmpty)
                }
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
                    Text("Soutirage de la maison, hors charge secteur du SolarFlow.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Absente sans Smart CT ce jour-là : la carte Réseau en donne la raison.
    @ViewBuilder
    private func selfSufficiencyCard(_ curves: DayCurves) -> some View {
        if !curves.grid.isEmpty {
            let ratio = DayTotals(curves: curves).selfSufficiency
            MetricCard(title: "Autosuffisance", systemImage: "leaf.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    total("de la consommation sans le réseau", Format.percent(ratio))
                    DayCurveChart(day: day, runs: Self.runs(curves.selfSufficiencyMeans, scale: 100),
                                  title: String(localized: "Autosuffisance"),
                                  color: batteryColor, unit: "%", fixedDomain: 0...100, hover: hover)
                        .equatable()
                    if ratio == nil {
                        note("Pas assez de mesures du Smart CT pour un taux sur la journée : il en faut sur au moins la moitié du temps mesuré.")
                    }
                }
            }
        }
    }

    // MARK: - Éléments

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Légende des cartes simulées, ou la raison de l'absence de projection.
    @ViewBuilder
    private func simulationLegend(_ color: Color, measured: Bool = true) -> some View {
        if let forecast = todayForecast {
            if forecast.hasSimulation {
                legend(color: color, forecast: "Projeté jusqu'à minuit (consommation type, réglages actuels)",
                       measured: measured)
            } else if forecast.status == .ready {
                Text("Pas de projection : niveau de batterie ou historique de consommation encore inconnu.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func legend(color: Color, forecast label: LocalizedStringKey, measured: Bool = true) -> some View {
        HStack(spacing: 14) {
            if measured { legendItem("Mesuré", color: color, dashed: false) }
            legendItem(label, color: color, dashed: true)
        }
    }

    private func legendItem(_ label: LocalizedStringKey, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule()
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 3] : []))
                .frame(width: 18, height: 2)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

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

/// Un point daté d'une courbe prévue, dans l'unité affichée.
struct ChartPoint: Equatable {
    let date: Date
    let value: Double
}

/// Heure survolée partagée par les courbes du jour. Seule la couche de survol
/// (`HoverMarker`) la lit : la changer ne reconstruit pas les graphes.
@Observable
final class HoverState {
    var date: Date?
}

/// Courbe d'une journée sur 24 h : ligne fine + remplissage en dégradé,
/// grille en pointillés, axe des valeurs à droite.
///
/// `Equatable` : les données comparées, la carte ne se redessine pas quand la
/// vue parente est réévaluée sans que sa courbe ait changé.
struct DayCurveChart: View, Equatable {
    let day: String
    /// Une entrée par segment mesuré, alignée sur les 288 tranches.
    let runs: [[Double?]]
    /// Titre lu par VoiceOver (description du graphique).
    let title: String
    let color: Color
    let unit: String
    var signedAxis = false
    var fixedDomain: ClosedRange<Double>?
    /// Capacité des packs : seconde lecture d'un niveau survolé (« 78 % · 8,24 kWh »).
    var capacityWh: Double?
    /// Prévision dans l'unité affichée, en pointillés ; vide hors d'aujourd'hui.
    var forecast: [ChartPoint] = []
    /// Repère « Maintenant », posé quand une prévision est affichée.
    var now: Date?
    let hover: HoverState

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.day == rhs.day && lhs.runs == rhs.runs && lhs.title == rhs.title
            && lhs.color == rhs.color && lhs.unit == rhs.unit && lhs.signedAxis == rhs.signedAxis
            && lhs.fixedDomain == rhs.fixedDomain && lhs.capacityWh == rhs.capacityWh
            && lhs.forecast == rhs.forecast && lhs.now == rhs.now
            && lhs.hover === rhs.hover
    }

    /// Minuit du jour affiché. Lu une seule fois par rendu et passé aux
    /// calculs : `Monitor.date(fromDayKey:)` passe par un DateFormatter, et la
    /// 3.0.2 le rappelait pour chaque point — 30 % du fil principal pendant un
    /// défilement (Instruments, 2026-12-14).
    private var resolvedMidnight: Date { Monitor.date(fromDayKey: day) ?? Calendar.current.startOfDay(for: .now) }

    private struct Point: Identifiable {
        let id: Int
        let series: String
        let date: Date
        let value: Double
    }

    private func points(from midnight: Date) -> [Point] {
        runs.enumerated().flatMap { run, values in
            values.enumerated().compactMap { index, value in
                value.map {
                    Point(id: run * 10_000 + index, series: "m\(run)",
                          date: midnight.addingTimeInterval(Double(index * DayCurves.bucketMinutes * 60)),
                          value: $0)
                }
            }
        }
    }

    var body: some View {
        let midnight = resolvedMidnight
        let points = points(from: midnight)
        let domain = midnight...midnight.addingTimeInterval(24 * 3600)
        // Dégradés créés une fois, pas à chaque point.
        let measuredFill = LinearGradient(colors: [color.opacity(0.28), color.opacity(0.04)],
                                          startPoint: .top, endPoint: .bottom)
        let forecastFill = LinearGradient(colors: [color.opacity(0.12), color.opacity(0.02)],
                                          startPoint: .top, endPoint: .bottom)
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                         yEnd: .value(unit, point.value), series: .value("Série", point.series))
                    .foregroundStyle(measuredFill)
                LineMark(x: .value("Heure", point.date), y: .value(unit, point.value),
                         series: .value("Série", point.series))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            // Prévision : même teinte (contraste ≥ 3:1), en pointillés sur un
            // remplissage plus pâle.
            ForEach(Array(forecast.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                         yEnd: .value(unit, point.value), series: .value("Série", "forecast"))
                    .foregroundStyle(forecastFill)
                LineMark(x: .value("Heure", point.date), y: .value(unit, point.value),
                         series: .value("Série", "forecast"))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            if let now, !forecast.isEmpty, domain.contains(now) {
                RuleMark(x: .value("Maintenant", now))
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .center, spacing: 2,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("Maintenant")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.teal, in: Capsule())
                    }
            }
            if signedAxis {
                RuleMark(y: .value("Zéro", 0))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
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
        .modifier(SharedHover(hover: hover, domain: domain,
                              text: { valueText(at: $0, midnight: midnight) }))
        .frame(height: DayChartLayout.height)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, xTitle: String(localized: "Heure"), unit: unit,
            series: [.init(name: title, points: points.map { (HourLabel.text($0.date), $0.value) })]
                + (forecast.isEmpty ? [] : [.init(name: String(localized: "Prévu"),
                                                  points: forecast.map { (HourLabel.text($0.date), $0.value) })])))
    }

    /// Valeur de la tranche de 5 min survolée, « — » quand elle n'a pas été mesurée.
    private func valueText(at date: Date, midnight: Date) -> String {
        let bucket = Int(date.timeIntervalSince(midnight)) / (DayCurves.bucketMinutes * 60)
        var measured: String?
        if bucket >= 0, bucket < DayCurves.bucketCount,
           let value = runs.lazy.compactMap({ $0[bucket] }).first {
            let main = "\(Self.format(value)) \(unit)"
            measured = capacityWh.map {
                "\(main) · \(Format.kilowattHours(BatteryPack.storedWh(percent: value, capacityWh: $0)))"
            } ?? main
        }
        // Prévision au quart d'heure : le point le plus proche, à 7 min 30 près.
        let predicted = forecast
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            .flatMap { abs($0.date.timeIntervalSince(date)) <= 450 ? "\(Self.format($0.value)) \(unit)" : nil }
        switch (measured, predicted) {
        case let (measured?, predicted?): return String(localized: "mesuré \(measured) · prévu \(predicted)")
        case let (measured?, nil): return measured
        case let (nil, predicted?): return String(localized: "prévu \(predicted)")
        case (nil, nil): return "—"
        }
    }

    private static func format(_ value: Double) -> String {
        let magnitude = abs(value)
        return magnitude < 10 && magnitude != magnitude.rounded()
            ? value.formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(0)))
    }
}

struct OptionalYDomain: ViewModifier {
    let domain: ClosedRange<Double>?
    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content
        }
    }
}

/// Mise en page commune des courbes du jour : même hauteur, mêmes graduations
/// horaires et libellés de l'axe des valeurs de largeur fixe, pour que les
/// zones de tracé — et donc les heures — tombent au même endroit sur chaque
/// carte.
enum DayChartLayout {
    static let height: CGFloat = 180
    static let yLabelWidth: CGFloat = 54

    static func yLabel(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: yLabelWidth, alignment: .trailing)
    }

    static func hourAxis(every hours: Int = 3) -> some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: hours)) { value in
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
    static func clamp(_ date: Date, to domain: ClosedRange<Date>,
                      stepMinutes: Int = DayCurves.bucketMinutes) -> Date? {
        guard domain.contains(date) else { return nil }
        let step = TimeInterval(stepMinutes * 60)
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
/// affichée par toutes les courbes du jour. L'heure n'est écrite que quand la
/// tranche de 5 min change, et seul `HoverMarker` la lit.
struct SharedHover: ViewModifier {
    let hover: HoverState
    let domain: ClosedRange<Date>
    /// Pas de l'heure survolée : la tranche des mesures, le quart d'heure des projections.
    var stepMinutes = DayCurves.bucketMinutes
    let text: (Date) -> String

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        // L'heure survolée s'ouvre dans la scène Soleil.
                        .onTapGesture {
                            if let date = hover.date { MainNavigation.shared.showSun(at: date) }
                        }
                        .pointerStyle(.link)
                        .help(Text("Cliquez pour voir ce moment dans Soleil"))
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plot = proxy.plotFrame else { return }
                                let x = location.x - geometry[plot].origin.x
                                let date = proxy.value(atX: x, as: Date.self)
                                    .flatMap { DayChartLayout.clamp($0, to: domain, stepMinutes: stepMinutes) }
                                if hover.date != date { hover.date = date }
                            case .ended:
                                if hover.date != nil { hover.date = nil }
                            }
                        }
                    HoverMarker(hover: hover, proxy: proxy, plot: proxy.plotFrame.map { geometry[$0] },
                                domain: domain, text: text)
                }
            }
        }
    }
}

/// Repère vertical et bulle de l'heure survolée, dessinés par-dessus le
/// graphe : seule cette vue dépend de l'heure survolée.
private struct HoverMarker: View {
    let hover: HoverState
    let proxy: ChartProxy
    let plot: CGRect?
    let domain: ClosedRange<Date>
    let text: (Date) -> String
    @State private var calloutWidth: CGFloat = 120

    var body: some View {
        if let date = hover.date, domain.contains(date), let plot,
           let offset = proxy.position(forX: date) {
            let x = plot.minX + offset
            let half = calloutWidth / 2
            let calloutX = min(max(x, plot.minX + half), plot.maxX - half)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.35))
                    .frame(width: 1, height: plot.height)
                    .position(x: x, y: plot.midY)
                DayChartLayout.callout(time: date, value: text(date))
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { calloutWidth = $0 }
                    .position(x: calloutX, y: plot.minY + 10)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// « HH:mm » en 24 h, quelle que soit la locale.
enum HourLabel {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func text(_ date: Date) -> String { formatter.string(from: date) }
}

// MARK: - Prévision du jour

/// Prévisions de l'écran Mesures pour aujourd'hui, dans l'unité de chaque
/// carte : le solaire sur toute la journée (ciel clair × nébulosité), le
/// reste simulé de maintenant à minuit avec la consommation type et les
/// réglages actuels de la batterie — la « situation actuelle » de Projections.
struct TodayForecast {
    enum Status: Equatable {
        case ready, noSite, noPanelArrays, loadingWeather
        case weatherError(String)
    }

    let status: Status
    let now: Date
    /// Production prévue (kW), minuit → minuit.
    let solar: [ChartPoint]
    let upcomingSolarWh: Double
    let tomorrowSolarWh: Double?
    /// Batterie (kW, charge au-dessus de zéro), niveau (%), maison (kW), réseau (W).
    let battery: [ChartPoint]
    let level: [ChartPoint]
    let home: [ChartPoint]
    let grid: [ChartPoint]

    var hasSimulation: Bool { !level.isEmpty }

    /// Calcul pur, appelé par `ProjectionService` : profil et calibration
    /// sont ceux déjà calculés pour Projections (même source, mêmes chiffres).
    static func make(_ source: ProjectionService.Source, loadProfile profile: [Double?],
                     calibration: EnergyForecast.Calibration?,
                     correction: SolarCorrection = .none) -> TodayForecast {
        let now = source.now, calendar = source.calendar
        let latitude = source.latitude, longitude = source.longitude
        let weatherError = source.weatherError
        let midnight = calendar.startOfDay(for: now)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: midnight)
            ?? midnight.addingTimeInterval(24 * 3600)
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let arrays = source.arrays
        let hasSite = latitude != 0 || longitude != 0
        let cloud = source.weather?.hourlyCloud ?? []
        func curve(from: Date, to: Date) -> [SolarForecast.Point] {
            guard hasSite, to > from else { return [] }
            return SolarForecast.curve(calendar: calendar, arrays: arrays, latitude: latitude, longitude: longitude,
                                       from: from, hours: to.timeIntervalSince(from) / 3600, cloudCover: cloud,
                                       correction: correction)
        }
        // Passé et avenir calculés séparément : une météo sans les heures
        // passées n'efface pas la prévision à venir.
        let past = curve(from: midnight, to: start)
        let upcoming = curve(from: start, to: nextMidnight)
        let tomorrow = curve(from: nextMidnight, to: nextMidnight.addingTimeInterval(24 * 3600))
        let status: Status = if !hasSite {
            .noSite
        } else if arrays.isEmpty {
            .noPanelArrays
        } else if past.isEmpty && upcoming.isEmpty {
            weatherError.map(Status.weatherError) ?? .loadingWeather
        } else {
            .ready
        }

        var steps: [EnergyForecast.Step] = []
        var startLevel: Double?
        if let state = source.state, let level = state.electricLevel, !upcoming.isEmpty {
            if let calibration, profile.contains(where: { $0 != nil }) {
                let current = CurrentBattery(
                    level: level, knownFloor: state.socMin, knownCeiling: state.socMax,
                    outputLimit: state.outputLimit.flatMap { $0 > 0 ? $0 : nil })
                let battery = EnergyForecast.Battery(level: level, floor: current.floor,
                                                     ceiling: max(current.ceiling, current.floor),
                                                     outputLimit: current.outputLimit)
                steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: upcoming) {
                    EnergyForecast.value(of: profile, at: $0, calendar: calendar)
                }
                startLevel = level
            }
        }
        let quarter: TimeInterval = 900
        return TodayForecast(
            status: status, now: now,
            solar: (past + upcoming).map { ChartPoint(date: $0.date, value: $0.watts / 1000) },
            upcomingSolarWh: SolarForecast.energyWh(upcoming),
            tomorrowSolarWh: tomorrow.isEmpty ? nil : SolarForecast.energyWh(tomorrow),
            // Batterie stockée décharge > 0, affichée charge en haut.
            battery: steps.map { ChartPoint(date: $0.date, value: -$0.batteryWatts / 1000) },
            level: steps.isEmpty ? [] : [ChartPoint(date: start, value: startLevel ?? 0)]
                + steps.map { ChartPoint(date: $0.date.addingTimeInterval(quarter), value: $0.level) },
            home: steps.map { ChartPoint(date: $0.date, value: $0.homeWatts / 1000) },
            grid: steps.map { ChartPoint(date: $0.date, value: $0.gridWatts) })
    }
}

extension Monitor {
    /// Courbes des `count` jours qui précèdent `day`, collecteur 24/7 compris
    /// (il comble les nuits où le Mac dormait).
    func loadRecentCurves(before day: String, count: Int) async -> [DayCurves] {
        var result: [DayCurves] = []
        var key = day
        for _ in 0..<count {
            guard let date = Monitor.date(fromDayKey: key),
                  let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) else { break }
            key = Monitor.dayKey(previous)
            await loadServerCurves(day: key)
            if let curves = await loadDayCurves(for: key) { result.append(curves) }
        }
        return result
    }
}
