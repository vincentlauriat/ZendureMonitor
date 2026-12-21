import Accessibility
import SwiftUI

/// Description d'un graphique pour VoiceOver (graphiques audio, lecture des
/// points) : une série par courbe ou par jeu de barres, abscisses en libellés
/// (heures, jours), ordonnées dans l'unité affichée.
struct ChartDescriptor: AXChartDescriptorRepresentable {
    struct Series {
        var name: String
        var points: [(x: String, y: Double)]
        var isContinuous = true
    }

    var title: String
    var summary: String? = nil
    var xTitle: String
    var unit: String
    var series: [Series]
    /// Ordonnée telle que VoiceOver la dit ; par défaut, une décimale et `unit`.
    var spokenValue: ((Double) -> String)? = nil

    func makeChartDescriptor() -> AXChartDescriptor {
        // Ordre des abscisses : celui de leur première apparition.
        var categories: [String] = []
        var seen = Set<String>()
        for serie in series {
            for point in serie.points where seen.insert(point.x).inserted {
                categories.append(point.x)
            }
        }
        let values = series.flatMap { $0.points.map(\.y) }
        let low = min(values.min() ?? 0, 0)
        let high = max(values.max() ?? 0, low + 1)
        let unit = self.unit
        let spokenValue = self.spokenValue
        let xAxis = AXCategoricalDataAxisDescriptor(title: xTitle, categoryOrder: categories)
        let yAxis = AXNumericDataAxisDescriptor(title: unit, range: low...high, gridlinePositions: []) { value in
            spokenValue?(value) ?? "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
        }
        return AXChartDescriptor(
            title: title,
            summary: summary,
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: series.map { serie in
                AXDataSeriesDescriptor(name: serie.name, isContinuous: serie.isContinuous,
                                       dataPoints: serie.points.map { AXDataPoint(x: $0.x, y: $0.y) })
            }
        )
    }
}
