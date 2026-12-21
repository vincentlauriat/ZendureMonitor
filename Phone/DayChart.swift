import Charts
import SwiftUI
import ZendureCore

/// Courbes d'un jour (moyennes 5 min du collecteur) : solaire, maison, réseau.
struct DayChart: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.dynamicTypeSize) private var typeSize
    let curves: DayCurves?
    let height: CGFloat
    /// Faux pour un jour passé (Mesures).
    var isToday = true

    private struct Point: Identifiable {
        let minute: Int
        let watts: Double
        let series: String
        /// Tranches qui se suivent : la ligne se coupe là où rien n'a été mesuré.
        let segment: Int
        var id: String { "\(series)-\(minute)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isToday ? "Aujourd'hui" : "Puissances du jour").font(.headline).accessibilityAddTraits(.isHeader)
            if points.isEmpty {
                Text(isToday ? "Pas encore de courbe pour aujourd'hui." : "Aucune courbe pour ce jour.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height / 2)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Heure", point.minute),
                             y: .value("W", point.watts),
                             series: .value("Segment", "\(point.series)-\(point.segment)"))
                        .foregroundStyle(by: .value("Série", point.series))
                        .lineStyle(by: .value("Série", point.series))
                        .interpolationMethod(.monotone)
                }
                .chartForegroundStyleScale([
                    String(localized: "Solaire"): Palette.solar,
                    String(localized: "Maison"): Palette.home,
                    String(localized: "Réseau"): Palette.grid,
                ])
                // Tirets distincts quand les couleurs ne doivent pas suffire.
                .chartLineStyleScale([
                    String(localized: "Solaire"): StrokeStyle(lineWidth: 2),
                    String(localized: "Maison"): StrokeStyle(lineWidth: 2, dash: differentiate ? [6, 3] : []),
                    String(localized: "Réseau"): StrokeStyle(lineWidth: 2, dash: differentiate ? [2, 3] : []),
                ])
                .chartXScale(domain: 0...(24 * 60))
                .chartXAxis {
                    AxisMarks(values: Array(stride(from: 0, through: 24 * 60, by: 6 * 60))) { value in
                        AxisGridLine()
                        AxisValueLabel { if let m = value.as(Int.self) { Text("\(m / 60) h") } }
                    }
                }
                // Axes et légende agrandis : la courbe garde sa place.
                .frame(height: typeSize.stacks ? height * 1.7 : height)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Puissances du jour")
                .accessibilityValue(curves.map { Self.summary($0) } ?? "")
                .accessibilityChartDescriptor(descriptor)
                if let curves {
                    Text("Produit \(Format.kilowattHours(curves.solarWh)) · consommé \(Format.kilowattHours(curves.homeWh))")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Produit \(Spoken.energy(curves.solarWh)), consommé \(Spoken.energy(curves.homeWh))")
                }
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private static func series(_ curves: DayCurves) -> [(name: String, means: [Double?])] {
        [
            (String(localized: "Solaire"), curves.solar.means),
            (String(localized: "Maison"), curves.home.means),
            (String(localized: "Réseau"), curves.grid.means),
        ]
    }

    /// Courbes résumées : « Solaire : de 0 watt à 1,8 kilowatt, maximum à
    /// 13:05, dernière valeur 450 watts. »
    static func summary(_ curves: DayCurves) -> String {
        series(curves).compactMap { name, means in
            let values = means.enumerated().compactMap { bucket, value in value.map { (bucket, $0) } }
            guard let low = values.min(by: { $0.1 < $1.1 }), let high = values.max(by: { $0.1 < $1.1 }),
                  let last = values.last else { return nil }
            return String(localized: "\(name) : de \(Spoken.power(low.1)) à \(Spoken.power(high.1)), maximum à \(clock(high.0)), dernière valeur \(Spoken.power(last.1)).")
        }
        .joined(separator: " ")
    }

    private static func clock(_ bucket: Int) -> String {
        let minute = bucket * DayCurves.bucketMinutes
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private var descriptor: ChartDescriptor {
        ChartDescriptor(
            title: String(localized: "Puissances du jour"), summary: curves.map { Self.summary($0) },
            xTitle: String(localized: "Heure"), unit: String(localized: "watts"),
            series: (curves.map { Self.series($0) } ?? []).map { name, means in
                .init(name: name, points: means.enumerated().compactMap { bucket, value in
                    value.map { (Self.clock(bucket), $0) }
                })
            }.filter { !$0.points.isEmpty },
            spokenValue: Spoken.power)
    }

    private var points: [Point] {
        guard let curves else { return [] }
        var result: [Point] = []
        for (name, means) in Self.series(curves) {
            var segment = 0
            for (bucket, value) in means.enumerated() {
                if let value {
                    result.append(Point(minute: bucket * DayCurves.bucketMinutes, watts: value, series: name, segment: segment))
                } else {
                    segment += 1
                }
            }
        }
        return result
    }
}
