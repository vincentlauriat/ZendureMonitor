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
    /// Faux sans consommation totale ni réseau (compte Zendure).
    var wholeHome = true
    /// Ce qui manque à la courbe : grandeur masquée, batterie muette.
    var notes: [String] = []
    /// Heure suivie avec la scène ; nil quand la courbe se lit seule.
    var cursor: SceneCursor?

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
                Text(!notes.isEmpty ? "Pas de courbe à montrer." : isToday ? "Pas encore de courbe pour aujourd'hui." : "Aucune courbe pour ce jour.")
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
                .chartForegroundStyleScale(domain: names, range: [Palette.solar, Palette.home, Palette.grid].prefix(names.count).map { $0 })
                // Tirets distincts quand les couleurs ne doivent pas suffire.
                .chartLineStyleScale(domain: names, range: [
                    StrokeStyle(lineWidth: 2),
                    StrokeStyle(lineWidth: 2, dash: differentiate ? [6, 3] : []),
                    StrokeStyle(lineWidth: 2, dash: differentiate ? [2, 3] : []),
                ].prefix(names.count).map { $0 })
                .chartXScale(domain: 0...(24 * 60))
                .chartXAxis {
                    AxisMarks(values: Array(stride(from: 0, through: 24 * 60, by: 6 * 60))) { value in
                        AxisGridLine()
                        AxisValueLabel { if let m = value.as(Int.self) { Text("\(m / 60) h") } }
                    }
                }
                .modifier(MinuteSelection(cursor: cursor))
                // Axes et légende agrandis : la courbe garde sa place.
                .frame(height: typeSize.stacks ? height * 1.7 : height)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Puissances du jour")
                .accessibilityValue(curves.map { Self.summary($0, wholeHome: wholeHome) } ?? "")
                .accessibilityChartDescriptor(descriptor)
                if let curves {
                    Text(wholeHome ? "Produit \(Format.kilowattHours(curves.solarWh)) · consommé \(Format.kilowattHours(curves.homeWh))"
                         : "Produit \(Format.kilowattHours(curves.solarWh)) · fourni \(Format.kilowattHours(curves.homeWh))")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel(wholeHome ? "Produit \(Spoken.energy(curves.solarWh)), consommé \(Spoken.energy(curves.homeWh))"
                                            : "Produit \(Spoken.energy(curves.solarWh)), fourni \(Spoken.energy(curves.homeWh))")
                }
            }
            ForEach(notes, id: \.self) { MeasureNote($0) }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private static func homeName(_ wholeHome: Bool) -> String {
        wholeHome ? String(localized: "Maison") : String(localized: "Fourni")
    }

    private var names: [String] {
        [String(localized: "Solaire"), Self.homeName(wholeHome)] + (wholeHome ? [String(localized: "Réseau")] : [])
    }

    private static func series(_ curves: DayCurves, _ wholeHome: Bool) -> [(name: String, means: [Double?])] {
        [
            (String(localized: "Solaire"), curves.solar.means),
            (homeName(wholeHome), curves.home.means),
        ] + (wholeHome ? [(String(localized: "Réseau"), curves.grid.means)] : [])
    }

    /// Courbes résumées : « Solaire : de 0 watt à 1,8 kilowatt, maximum à
    /// 13:05, dernière valeur 450 watts. »
    static func summary(_ curves: DayCurves, wholeHome: Bool = true) -> String {
        series(curves, wholeHome).compactMap { name, means in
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
            title: String(localized: "Puissances du jour"), summary: curves.map { Self.summary($0, wholeHome: wholeHome) },
            xTitle: String(localized: "Heure"), unit: String(localized: "watts"),
            series: (curves.map { Self.series($0, wholeHome) } ?? []).map { name, means in
                .init(name: name, points: means.enumerated().compactMap { bucket, value in
                    value.map { (Self.clock(bucket), $0) }
                })
            }.filter { !$0.points.isEmpty },
            spokenValue: Spoken.power)
    }

    private var points: [Point] {
        guard let curves else { return [] }
        var result: [Point] = []
        for (name, means) in Self.series(curves, wholeHome) {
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

/// Glisser sur la courbe d'aujourd'hui choisit l'heure que montre la scène.
private struct MinuteSelection: ViewModifier {
    let cursor: SceneCursor?

    func body(content: Content) -> some View {
        if let cursor {
            content
                .chartXSelection(value: Binding<Int?>(get: { cursor.date.map(Self.minute) }, set: { minute in
                    guard let minute, (0..<24 * 60).contains(minute),
                          let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()),
                          date <= Date() else { return }
                    cursor.pick(date)
                }))
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                            SceneCursorLine(cursor: cursor, x: { proxy.position(forX: Self.minute($0)) }, plot: plot)
                        }
                    }
                }
        } else {
            content
        }
    }

    private static func minute(_ date: Date) -> Int {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }
}
