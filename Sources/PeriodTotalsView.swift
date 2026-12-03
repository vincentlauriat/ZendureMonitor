import Charts
import SwiftUI
import ZendureCore

/// Vue Semaine / Mois / Année : une barre par jour (par mois sur l'année),
/// à partir des totaux de l'app et du collecteur 24/7. Les jours sans mesure
/// sont des trous, jamais des zéros, et le nombre de jours mesurés est affiché.
struct PeriodTotalsView: View {
    @EnvironmentObject private var monitor: Monitor
    let kind: PeriodKind
    /// Un jour quelconque de la période affichée.
    @Binding var anchor: Date
    /// Totaux chargés hors de `body` (EnergyStore), avec la période concernée.
    @State private var loaded: (key: String, totals: [String: DayTotals])?

    /// Charge et décharge : une seule teinte (batterie) ; le sens se lit au
    /// signe, la décharge sous zéro.
    private let batteryColor = EnergyPalette.battery
    private let homeColor = EnergyPalette.home
    private let gridColor = EnergyPalette.grid
    private let solarColor = EnergyPalette.solar

    private var today: String { monitor.todayCurves.day }
    private var days: [String] { PeriodCalendar.dayKeys(kind, containing: anchor) }
    private var isCurrentPeriod: Bool { days.contains(today) || (days.last ?? "") > today }

    /// Période affichée : les totaux chargés ne valent que pour elle.
    private var loadKey: String { "\(kind.rawValue)-\(days.first ?? "")" }

    var body: some View {
        let isLoaded = loaded?.key == loadKey
        let totals = isLoaded ? loaded?.totals ?? [:] : [:]
        let bars = PeriodCalendar.bars(kind, containing: anchor, totals: totals)
        let summary = PeriodCalendar.summary(kind, containing: anchor, totals: totals, today: today)
        VStack(alignment: .leading, spacing: 16) {
            navigator(summary, isLoaded: isLoaded)
            if !isLoaded {
                EmptyView()
            } else if summary.measuredDays == 0 {
                Text("Aucune mesure sur cette période : les totaux viennent de l'app et du collecteur 24/7.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 24)
            } else {
                batteryCard(bars, summary)
                barCard(title: "Consommation", chartTitle: String(localized: "Consommation"), systemImage: "house.fill",
                        label: "Consommation totale", total: summary.homeWh,
                        bars: bars, value: \.homeWh, color: homeColor)
                gridCard(bars, summary)
                barCard(title: "Production solaire", chartTitle: String(localized: "Production solaire"),
                        systemImage: "sun.max.fill",
                        label: "Production", total: summary.solarWh,
                        bars: bars, value: \.solarWh, color: solarColor)
            }
        }
        .task(id: "\(kind.rawValue)-\(days.first ?? "")-\(monitor.historyServer)") {
            await monitor.loadServerTotals(for: days)
        }
        // Rechargé au changement de période et de données (relevé du jour,
        // collecteur, import) — lectures servies par le cache de l'EnergyStore.
        .task(id: "\(loadKey)|\(monitor.energyRevision)") {
            let key = loadKey
            let totals = await monitor.loadDayTotals(for: days)
            guard !Task.isCancelled else { return }
            loaded = (key, totals)
        }
    }

    // MARK: - Navigation

    private func navigator(_ summary: PeriodSummary, isLoaded: Bool) -> some View {
        VStack(spacing: 4) {
            HStack {
                Button {
                    anchor = PeriodCalendar.shift(kind, anchor, by: -1)
                } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("Période précédente")
                .accessibilityLabel(Text("Période précédente"))

                Spacer()
                Text(title)
                    .font(.headline)
                    .monospacedDigit()
                Spacer()

                Button {
                    anchor = PeriodCalendar.shift(kind, anchor, by: 1)
                } label: { Image(systemName: "chevron.right") }
                .disabled(isCurrentPeriod)
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("Période suivante")
                .accessibilityLabel(Text("Période suivante"))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            HStack(spacing: 4) {
                Text("\(summary.measuredDays) jours mesurés sur \(summary.elapsedDays)")
                if summary.partialDays > 0 {
                    Text("· dont \(summary.partialDays) partiels")
                        .help("Jours mesurés sur moins de 90 % de la journée (Mac en veille, collecteur arrêté…)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            // Masqué (place gardée) tant que les totaux de la période ne sont pas chargés.
            .opacity(isLoaded ? 1 : 0)
        }
    }

    private var title: String {
        let (start, end) = PeriodCalendar.interval(kind, containing: anchor)
        switch kind {
        case .week:
            let last = PeriodCalendar.calendar.date(byAdding: .day, value: -1, to: end) ?? end
            return (start..<last).formatted(.interval.day().month(.abbreviated).year())
        case .month:
            return start.formatted(.dateTime.month(.wide).year())
        case .year:
            return start.formatted(.dateTime.year())
        }
    }

    // MARK: - Cartes

    private func batteryCard(_ bars: [PeriodBar], _ summary: PeriodSummary) -> some View {
        MetricCard(title: "Batterie", systemImage: "battery.75percent") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    total("Chargé", summary.chargedWh)
                    Spacer()
                    total("Déchargé", summary.dischargedWh, alignment: .trailing)
                }
                PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Batterie"), series: [
                    .init(name: "charged", label: String(localized: "Chargé"),
                          color: batteryColor) { $0.chargedWh },
                    .init(name: "discharged", label: String(localized: "Déchargé"),
                          color: batteryColor) { $0.dischargedWh.map { -$0 } },
                ])
                HStack {
                    Text("↑ charge").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text("↓ décharge").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func gridCard(_ bars: [PeriodBar], _ summary: PeriodSummary) -> some View {
        MetricCard(title: "Réseau", systemImage: "bolt.horizontal.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if let grid = summary.gridWh {
                    total("Du réseau", grid)
                    PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Réseau"), series: [
                        .init(name: "grid", label: String(localized: "Du réseau"), color: gridColor) { $0.gridWh },
                    ])
                    Text("Soutirage de la maison, hors charge secteur du SolarFlow. Les jours sans Smart CT joignable n'ont pas de barre.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Aucune mesure du Smart CT sur cette période.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func barCard(title: LocalizedStringKey, chartTitle: String, systemImage: String, label: LocalizedStringKey,
                         total value: Double, bars: [PeriodBar],
                         value path: KeyPath<PeriodBar, Double?>, color: Color) -> some View {
        MetricCard(title: title, systemImage: systemImage) {
            VStack(alignment: .leading, spacing: 10) {
                total(label, value)
                PeriodBarChart(kind: kind, bars: bars, title: chartTitle, series: [
                    .init(name: "total", label: chartTitle, color: color) { $0[keyPath: path] },
                ])
            }
        }
    }

    private func total(_ label: LocalizedStringKey, _ wh: Double,
                       alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Format.kilowattHours(wh))
                .font(.system(.title, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
    }
}

/// Histogramme en kWh : une barre par jour, ou par mois sur l'année.
private struct PeriodBarChart: View {
    struct Series {
        let name: String
        /// Nom lu par VoiceOver.
        let label: String
        let color: Color
        let value: (PeriodBar) -> Double?
    }

    let kind: PeriodKind
    let bars: [PeriodBar]
    /// Titre lu par VoiceOver (description du graphique).
    let title: String
    let series: [Series]

    private struct Point: Identifiable {
        let id: String
        let series: String
        let date: Date
        let kwh: Double
    }

    private var unit: Calendar.Component { kind == .year ? .month : .day }

    var body: some View {
        let points = series.flatMap { serie in
            bars.compactMap { bar in
                serie.value(bar).map {
                    Point(id: "\(serie.name)-\(bar.id)", series: serie.name, date: bar.start, kwh: $0 / 1000)
                }
            }
        }
        let colors = Dictionary(series.map { ($0.name, $0.color) }, uniquingKeysWith: { first, _ in first })
        let domain = (bars.first?.start ?? .now)...(PeriodCalendar.calendar.date(
            byAdding: unit, value: 1, to: bars.last?.start ?? .now) ?? .now)
        Chart(points) { point in
            BarMark(x: .value("Date", point.date, unit: unit),
                    y: .value("kWh", point.kwh))
                .foregroundStyle(colors[point.series] ?? .accentColor)
                .cornerRadius(2)
        }
        .chartXScale(domain: domain)
        .chartXAxis {
            switch kind {
            case .week:
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                }
            case .month:
                AxisMarks(values: .stride(by: .day, count: 5)) { _ in
                    AxisValueLabel(format: .dateTime.day(), centered: true)
                }
            case .year:
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text("\(number.formatted(.number.precision(.fractionLength(0...1)))) kWh")
                    }
                }
            }
        }
        .frame(height: 170)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, xTitle: String(localized: "Date"), unit: "kWh",
            series: series.map { serie in
                .init(name: serie.label, points: bars.compactMap { bar in
                    serie.value(bar).map { (axisLabel(bar.start), $0 / 1000) }
                }, isContinuous: false)
            }))
    }

    private func axisLabel(_ date: Date) -> String {
        kind == .year
            ? date.formatted(.dateTime.month(.wide).year())
            : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
