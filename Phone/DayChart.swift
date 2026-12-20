import Charts
import SwiftUI
import ZendureCore

/// Courbe du jour (moyennes 5 min du collecteur) : solaire, maison, réseau.
struct DayChart: View {
    let curves: DayCurves?
    let height: CGFloat

    private struct Point: Identifiable {
        let minute: Int
        let watts: Double
        let series: String
        var id: String { "\(series)-\(minute)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Aujourd'hui").font(.headline)
            if points.isEmpty {
                Text("Pas encore de courbe pour aujourd'hui.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height / 2)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Heure", point.minute),
                             y: .value("W", point.watts),
                             series: .value("Série", point.series))
                        .foregroundStyle(by: .value("Série", point.series))
                        .interpolationMethod(.monotone)
                }
                .chartForegroundStyleScale([
                    String(localized: "Solaire"): Palette.solar,
                    String(localized: "Maison"): Palette.home,
                    String(localized: "Réseau"): Palette.grid,
                ])
                .chartXScale(domain: 0...(24 * 60))
                .chartXAxis {
                    AxisMarks(values: Array(stride(from: 0, through: 24 * 60, by: 6 * 60))) { value in
                        AxisGridLine()
                        AxisValueLabel { if let m = value.as(Int.self) { Text("\(m / 60) h") } }
                    }
                }
                .frame(height: height)
                if let curves {
                    Text("Produit \(Format.kilowattHours(curves.solarWh)) · consommé \(Format.kilowattHours(curves.homeWh))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private var points: [Point] {
        guard let curves else { return [] }
        var result: [Point] = []
        let series: [(String, [Double?])] = [
            (String(localized: "Solaire"), curves.solar.means),
            (String(localized: "Maison"), curves.home.means),
            (String(localized: "Réseau"), curves.grid.means),
        ]
        for (name, means) in series {
            for (bucket, value) in means.enumerated() {
                if let value { result.append(Point(minute: bucket * DayCurves.bucketMinutes, watts: value, series: name)) }
            }
        }
        return result
    }
}
