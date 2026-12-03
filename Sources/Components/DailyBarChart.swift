import SwiftUI
import Charts

/// Histogramme de production quotidienne (kWh par jour), même langage visuel
/// que les sparklines : dégradé, coins arrondis, axes discrets.
struct DailyBarChart: View {
    var days: [DayEnergy]
    var color: Color
    /// Titre lu par VoiceOver (description du graphique).
    var accessibilityTitle: String = String(localized: "Production quotidienne")

    var body: some View {
        Chart(days) { day in
            BarMark(
                x: .value("Jour", day.date, unit: .day),
                y: .value("Wh", day.wh)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [color.opacity(day.day == days.last?.day ? 1.0 : 0.55),
                             color.opacity(day.day == days.last?.day ? 0.5 : 0.25)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .cornerRadius(3)
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            // Au plus trois repères : à 280–440 pt, davantage d'étiquettes
            // « 12 déc. » se chevauchent sous les 14 barres.
            AxisMarks(values: .stride(by: .day, count: max(1, (days.count + 2) / 3))) { _ in
                AxisValueLabel(format: .dateTime.day().month(), centered: true)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .chartLegend(.hidden)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: accessibilityTitle, xTitle: String(localized: "Jour"), unit: "kWh",
            series: [.init(name: accessibilityTitle,
                           points: days.map { ($0.date.formatted(.dateTime.day().month(.wide)), $0.wh / 1000) },
                           isContinuous: false)]))
    }
}
