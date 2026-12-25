import Charts
import Observation
import SwiftUI
import ZendureCore

// Cartes de Mesures : les mêmes graphiques que la section Mesures du Mac
// (`DayCurvesView`, `PeriodTotalsView`), dessinés pour le toucher et VoiceOver.

/// Unité d'un graphique : axe, lecture au toucher et texte de VoiceOver.
enum MeasureUnit: Equatable {
    case kilowatts, watts, percent, kilowattHours

    var symbol: String {
        switch self {
        case .kilowatts: "kW"
        case .watts: "W"
        case .percent: "%"
        case .kilowattHours: "kWh"
        }
    }

    /// Graduation de l'axe : une décimale au plus.
    func axis(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(symbol)"
    }

    /// Valeur lue sous le doigt.
    func text(_ value: Double) -> String {
        switch self {
        case .kilowatts: Format.watts(value * 1000)
        case .watts: Format.watts(value)
        case .percent: "\(Int(value.rounded())) %"
        case .kilowattHours: Format.kilowattHours(value * 1000)
        }
    }

    /// Unités en toutes lettres. Sans signe pour l'énergie : la série dit déjà
    /// « Déchargé ».
    func spoken(_ value: Double) -> String {
        switch self {
        case .kilowatts: Spoken.power(value * 1000)
        case .watts: Spoken.power(value)
        case .percent: "\(Int(value.rounded())) %"
        case .kilowattHours: Spoken.energy(abs(value) * 1000)
        }
    }
}

/// Ce que reçoit la maison. Sans Smart CT, sa consommation totale est inconnue :
/// jamais « consommé », seulement ce que fournissent la batterie et le solaire.
enum HomeWording {
    static func title(_ wholeHome: Bool) -> LocalizedStringKey {
        wholeHome ? "Consommation" : "Fourni par la batterie et le solaire"
    }
    static func series(_ wholeHome: Bool) -> String {
        wholeHome ? String(localized: "Consommation") : String(localized: "Fourni par la batterie et le solaire")
    }
    static func total(_ wholeHome: Bool) -> String {
        wholeHome ? String(localized: "Consommé") : String(localized: "Fourni")
    }
    static let missingMeter = String(localized: "Le compte Zendure ne transmet pas les mesures du Smart CT : la consommation totale, le réseau et l'autosuffisance ne sont pas connus.")
}

/// Fond, titre et contenu d'une carte.
struct MeasureCard<Content: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Un chiffre sous le titre d'une carte.
struct MeasureTotal: Identifiable {
    let label: String
    let value: String
    var detail: String?
    let spoken: String
    var id: String { label }

    static func energy(_ label: String, _ wh: Double) -> MeasureTotal {
        MeasureTotal(label: label, value: Format.kilowattHours(wh), spoken: Spoken.energy(wh))
    }

    /// Taux d'autosuffisance, ou un tiret dit « non mesurée ».
    static func rate(_ ratio: Double?) -> MeasureTotal {
        MeasureTotal(label: String(localized: "de la consommation sans le réseau"), value: Format.percent(ratio),
                     spoken: ratio.map { Format.percent($0) } ?? String(localized: "non mesurée"))
    }
}

/// Chiffres d'une carte, côte à côte ; empilés quand le texte est agrandi.
struct MeasureTotals: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let totals: [MeasureTotal]

    var body: some View {
        let layout = typeSize.stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                     : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            ForEach(totals) { total in
                VStack(alignment: .leading, spacing: 2) {
                    Text(total.label).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(typeSize.stacks ? 2 : 1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(total.value)
                            .font(.system(.title2, design: .rounded).weight(.semibold))
                        if let detail = total.detail {
                            Text(detail).font(.system(.subheadline, design: .rounded)).foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                }
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(total.label)
                .accessibilityValue(total.spoken)
            }
        }
    }
}

/// Note sous un graphique.
struct MeasureNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Jour

/// Heure touchée, partagée par les graphiques du jour : la même heure se lit
/// sur chaque carte. Seul `TouchMarker` la lit : suivre le doigt ne
/// reconstruit pas les courbes.
@Observable
final class TouchedTime {
    var date: Date?
}

/// Les six cartes d'un jour, dans l'ordre du Mac. Aujourd'hui, la prévision
/// prolonge le mesuré en pointillés jusqu'à minuit.
@MainActor
struct DayCards {
    let day: String
    let curves: DayCurves?
    /// Totaux du jour ; à défaut, ceux des courbes.
    var dayTotals: DayTotals?
    /// Courbes contredites par leur total : seul le total est montré.
    var hidden: Set<ZendureAppAPI.Quantity> = []
    /// Faux sans consommation totale ni réseau (compte Zendure).
    var wholeHome = true
    /// Prévision du jour affiché ; nil pour un jour passé ou tant qu'elle manque.
    var forecast: TodayForecast?
    /// Pourquoi la prévision d'aujourd'hui manque.
    var forecastNote: String?
    /// Capacité des packs, quand tous leurs modèles sont connus.
    var capacityWh: Double?
    let touch: TouchedTime

    /// Quelque chose a été mesuré ce jour-là.
    var isMeasured: Bool {
        if dayTotals?.isMeasured == true { return true }
        return curves.map { !$0.home.isEmpty || !$0.battery.isEmpty || !$0.solar.isEmpty } ?? false
    }

    var cards: [AnyView] {
        guard let curves, isMeasured else {
            // Avant la première mesure du jour, la prévision solaire suffit.
            return forecast?.solar.isEmpty == false ? [AnyView(solar(DayCurves(day: day)))] : []
        }
        var cards: [AnyView] = []
        if !curves.solar.isEmpty || totals(curves).solarWh > 0 || forecast != nil { cards.append(AnyView(solar(curves))) }
        cards.append(AnyView(battery(curves)))
        cards.append(AnyView(level(curves)))
        cards.append(AnyView(home(curves)))
        guard wholeHome else { return cards }
        cards.append(AnyView(grid(curves)))
        // Sans Smart CT ce jour-là, la carte Réseau en donne la raison.
        if !curves.grid.isEmpty { cards.append(AnyView(selfSufficiency(curves))) }
        return cards
    }

    static let hiddenCurve = String(localized: "Courbe non affichée : elle ne correspond pas au total donné par Zendure.")

    private func totals(_ curves: DayCurves) -> DayTotals { dayTotals ?? DayTotals(curves: curves) }

    private func solar(_ curves: DayCurves) -> some View {
        var totals = [MeasureTotal.energy(String(localized: "Produit"), totals(curves).solarWh)]
        if let forecast, forecast.status == .ready {
            totals.append(.energy(String(localized: "Encore attendu"), forecast.upcomingSolarWh))
            if let tomorrow = forecast.tomorrowSolarWh {
                totals.append(.energy(String(localized: "Prévu demain"), tomorrow))
            }
        }
        return MeasureCard(title: "Production solaire", symbol: "sun.max.fill", color: Palette.solar) {
            MeasureTotals(totals: totals)
            if hidden.contains(.solar) { MeasureNote(Self.hiddenCurve) } else {
                chart(String(localized: "Production solaire"), curves.solar.means, scale: 1 / 1000, .kilowatts,
                      Palette.solar, forecast: forecast?.solar)
            }
            if let forecastNote {
                MeasureNote(forecastNote)
            } else if forecast?.solar.isEmpty == false {
                ForecastLegend(color: Palette.solar, forecast: "Prévu selon la météo")
            }
        }
    }

    private func battery(_ curves: DayCurves) -> some View {
        MeasureCard(title: "Batterie", symbol: "battery.75percent", color: Palette.battery) {
            MeasureTotals(totals: [.energy(String(localized: "Chargé"), totals(curves).chargedWh),
                                   .energy(String(localized: "Déchargé"), totals(curves).dischargedWh)])
            // Enregistrée décharge > 0 ; affichée charge en haut, décharge en bas.
            if hidden.contains(.battery) { MeasureNote(Self.hiddenCurve) } else {
                chart(String(localized: "Batterie"), curves.battery.means, scale: -1 / 1000, .kilowatts,
                      Palette.battery, signed: true, forecast: forecast?.battery)
                MeasureNote(String(localized: "Charge au-dessus de zéro, décharge en dessous."))
            }
            simulationLegend(Palette.battery)
            if let forecast, forecast.status == .ready, !forecast.hasSimulation {
                MeasureNote(String(localized: "Pas de projection : niveau de batterie ou historique de consommation encore inconnu."))
            }
        }
    }

    private func level(_ curves: DayCurves) -> some View {
        let levels = curves.soc.means.compactMap { $0 }
        func total(_ label: String, _ percent: Double) -> MeasureTotal {
            let stored = capacityWh.map { BatteryPack.storedWh(percent: percent, capacityWh: $0) }
            let text = MeasureUnit.percent.text(percent)
            return MeasureTotal(label: label, value: text, detail: stored.map { Format.kilowattHours($0) },
                                spoken: [text, stored.map { Spoken.energy($0) }].compactMap { $0 }.joined(separator: ", "))
        }
        return MeasureCard(title: "Niveau de batterie", symbol: "gauge.with.dots.needle.50percent", color: Palette.battery) {
            if let low = levels.min(), let high = levels.max() {
                MeasureTotals(totals: [total(String(localized: "Minimum"), low), total(String(localized: "Maximum"), high)])
            }
            chart(String(localized: "Niveau de batterie"), curves.soc.means, .percent, Palette.battery,
                  domain: 0...100, capacityWh: capacityWh, forecast: forecast?.level)
            simulationLegend(Palette.battery)
        }
    }

    private func home(_ curves: DayCurves) -> some View {
        MeasureCard(title: HomeWording.title(wholeHome), symbol: "house.fill", color: Palette.home) {
            MeasureTotals(totals: [.energy(HomeWording.total(wholeHome), totals(curves).homeWh)])
            if hidden.contains(.supplied) { MeasureNote(Self.hiddenCurve) } else {
                chart(HomeWording.series(wholeHome), curves.home.means, scale: 1 / 1000, .kilowatts,
                      Palette.home, forecast: forecast?.home)
                simulationLegend(Palette.home)
            }
            if !wholeHome { MeasureNote(HomeWording.missingMeter) }
        }
    }

    private func grid(_ curves: DayCurves) -> some View {
        MeasureCard(title: "Réseau", symbol: "bolt.horizontal.fill", color: Palette.grid) {
            if curves.grid.isEmpty {
                MeasureNote(String(localized: "Aucune mesure du Smart CT ce jour-là."))
            } else {
                MeasureTotals(totals: [.energy(String(localized: "Du réseau"), totals(curves).gridToHomeWh)])
            }
            if !curves.grid.isEmpty || forecast?.grid.isEmpty == false {
                chart(String(localized: "Réseau"), curves.grid.means, .watts, Palette.grid, forecast: forecast?.grid)
                simulationLegend(Palette.grid, measured: !curves.grid.isEmpty)
            }
            if !curves.grid.isEmpty {
                MeasureNote(String(localized: "Soutirage de la maison, hors charge secteur du SolarFlow."))
                if let gap = totals(curves).meterGap() {
                    MeasureNote(String(localized: "Smart CT fiable \(Format.duration(minutes: gap.measuredMinutes)) sur \(Format.duration(minutes: gap.expectedMinutes)) : le soutirage est incomplet."))
                }
            }
        }
    }

    private func selfSufficiency(_ curves: DayCurves) -> some View {
        let ratio = totals(curves).selfSufficiency
        return MeasureCard(title: "Autosuffisance", symbol: "leaf.fill", color: .green) {
            MeasureTotals(totals: [.rate(ratio)])
            chart(String(localized: "Autosuffisance"), curves.selfSufficiencyMeans, scale: 100, .percent,
                  Palette.battery, domain: 0...100)
            if ratio == nil {
                MeasureNote(String(localized: "Pas assez de mesures du Smart CT pour un taux sur la journée : il en faut sur au moins la moitié du temps mesuré."))
            }
        }
    }

    private func chart(_ title: String, _ means: [Double?], scale: Double = 1, _ unit: MeasureUnit, _ color: Color,
                       signed: Bool = false, domain: ClosedRange<Double>? = nil, capacityWh: Double? = nil,
                       forecast points: [ChartPoint]? = nil) -> some View {
        DayCurveChart(day: day, title: title, values: means.map { $0.map { $0 * scale } }, unit: unit, color: color,
                      signed: signed, yDomain: domain, capacityWh: capacityWh, forecast: points ?? [],
                      now: forecast?.now, touch: touch)
            .equatable()
    }

    @ViewBuilder
    private func simulationLegend(_ color: Color, measured: Bool = true) -> some View {
        if forecast?.hasSimulation == true {
            ForecastLegend(color: color, forecast: "Projeté jusqu'à minuit", measured: measured)
        }
    }
}

/// Trait plein mesuré, pointillés prévus.
private struct ForecastLegend: View {
    let color: Color
    let forecast: LocalizedStringKey
    var measured = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var items: some View {
        if measured { item("Mesuré", dash: []) }
        item(forecast, dash: [3, 3])
    }

    private func item(_ label: LocalizedStringKey, dash: [CGFloat]) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 18, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
            .frame(width: 18, height: 2)
            Text(label)
        }
    }
}

/// Courbe d'une journée sur 24 h, coupée là où rien n'a été mesuré.
/// `Equatable` : non redessinée quand la vue parente l'est sans que ses
/// données aient changé (le relevé passe toutes les 5 s).
struct DayCurveChart: View, @MainActor Equatable {
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: String
    let title: String
    /// Moyennes par tranche de 5 min, dans l'unité affichée.
    let values: [Double?]
    let unit: MeasureUnit
    let color: Color
    var signed = false
    var yDomain: ClosedRange<Double>?
    /// Capacité des packs : le niveau touché se lit aussi en kWh.
    var capacityWh: Double?
    var forecast: [ChartPoint] = []
    var now: Date?
    let touch: TouchedTime

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.day == rhs.day && lhs.title == rhs.title && lhs.values == rhs.values && lhs.unit == rhs.unit
            && lhs.color == rhs.color && lhs.signed == rhs.signed && lhs.yDomain == rhs.yDomain
            && lhs.capacityWh == rhs.capacityWh && lhs.forecast == rhs.forecast && lhs.now == rhs.now
            && lhs.touch === rhs.touch
    }

    private struct Point: Identifiable {
        let id: Int
        let segment: String
        let date: Date
        let value: Double
    }

    private static let bucket = TimeInterval(DayCurves.bucketMinutes * 60)

    private func points(on axis: DayAxis) -> [Point] {
        var segment = 0
        return axis.values(values).enumerated().compactMap { index, value in
            guard let value else {
                segment += 1
                return nil
            }
            return Point(id: index, segment: "m\(segment)",
                         date: axis.date(ofSlot: index), value: value)
        }
    }

    var body: some View {
        let axis = DayAxis(day: day)
        let domain = axis.domain
        let points = points(on: axis)
        let fill = LinearGradient(colors: [color.opacity(0.28), color.opacity(0.04)], startPoint: .top, endPoint: .bottom)
        let forecastFill = LinearGradient(colors: [color.opacity(0.12), color.opacity(0.02)], startPoint: .top, endPoint: .bottom)
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                         yEnd: .value(unit.symbol, point.value), series: .value("Série", point.segment))
                    .foregroundStyle(fill)
                LineMark(x: .value("Heure", point.date), y: .value(unit.symbol, point.value),
                         series: .value("Série", point.segment))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(Array(forecast.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                         yEnd: .value(unit.symbol, point.value), series: .value("Série", "forecast"))
                    .foregroundStyle(forecastFill)
                LineMark(x: .value("Heure", point.date), y: .value(unit.symbol, point.value),
                         series: .value("Série", "forecast"))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            if let now, !forecast.isEmpty, domain.contains(now) {
                RuleMark(x: .value("Maintenant", now))
                    .foregroundStyle(Color.primary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            if signed {
                RuleMark(y: .value("Zéro", 0))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
            }
        }
        .chartXScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: axis.hourMarks(every: 6)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text("\(Calendar.current.component(.hour, from: date)) h").fixedSize()
                    }
                }
            }
        }
        .modifier(MeasureYAxis(unit: unit, domain: yDomain))
        // Glisser horizontalement lit une heure ; glisser verticalement défile.
        .chartXSelection(value: Binding(get: { touch.date }, set: { date in
            let bucket = date.flatMap { Self.clamp($0, to: domain) }
            if touch.date != bucket { touch.date = bucket }
        }))
        .chartOverlay { proxy in
            GeometryReader { geometry in
                TouchMarker(touch: touch, proxy: proxy, plot: proxy.plotFrame.map { geometry[$0] }, domain: domain) {
                    readout(at: $0, axis: axis)
                }
            }
        }
        .frame(height: typeSize.stacks ? 280 : 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Self.summary(values, unit: unit, signed: signed))
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, summary: Self.summary(values, unit: unit, signed: signed),
            xTitle: String(localized: "Heure"), unit: unit.symbol,
            series: [ChartDescriptor.Series(name: title, points: points.map { (Self.clock($0.date), $0.value) }),
                     ChartDescriptor.Series(name: String(localized: "Prévu"),
                                            points: forecast.map { (Self.clock($0.date), $0.value) })]
                .filter { !$0.points.isEmpty },
            spokenValue: unit.spoken))
    }

    /// Heure touchée ramenée à sa tranche de 5 min ; nil hors de la journée.
    static func clamp(_ date: Date, to domain: ClosedRange<Date>) -> Date? {
        guard domain.contains(date) else { return nil }
        let offset = (date.timeIntervalSince(domain.lowerBound) / bucket).rounded(.down) * bucket
        return domain.lowerBound.addingTimeInterval(offset)
    }

    /// « 13:05 · 1,84 kW », et la prévision au quart d'heure le plus proche.
    func readout(at date: Date, axis: DayAxis) -> String {
        let measured = axis.value(at: date, in: values).map { value in
            let text = unit.text(value)
            return capacityWh.map {
                "\(text) · \(Format.kilowattHours(BatteryPack.storedWh(percent: value, capacityWh: $0)))"
            } ?? text
        }
        let predicted = forecast
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            .flatMap { abs($0.date.timeIntervalSince(date)) <= 450 ? unit.text($0.value) : nil }
        let value: String = switch (measured, predicted) {
        case let (measured?, predicted?): String(localized: "\(measured) · prévu \(predicted)")
        case let (measured?, nil): measured
        case let (nil, predicted?): String(localized: "prévu \(predicted)")
        case (nil, nil): "—"
        }
        return "\(Self.clock(date)) · \(value)"
    }

    /// Étendue, heure du maximum et dernière valeur ; pour la batterie, les
    /// plus fortes charge et décharge.
    static func summary(_ values: [Double?], unit: MeasureUnit, signed: Bool = false) -> String {
        let known = values.enumerated().compactMap { index, value in value.map { (index: index, value: $0) } }
        guard let low = known.min(by: { $0.value < $1.value }), let high = known.max(by: { $0.value < $1.value }),
              let last = known.last else { return String(localized: "Aucune mesure") }
        if signed {
            var parts: [String] = []
            if high.value > 0 {
                parts.append(String(localized: "charge maximale \(unit.spoken(high.value)) à \(clock(bucket: high.index))"))
            }
            if low.value < 0 {
                parts.append(String(localized: "décharge maximale \(unit.spoken(-low.value)) à \(clock(bucket: low.index))"))
            }
            return parts.isEmpty ? String(localized: "au repos") : parts.joined(separator: ", ")
        }
        return String(localized: "de \(unit.spoken(low.value)) à \(unit.spoken(high.value)), maximum à \(clock(bucket: high.index)), dernière valeur \(unit.spoken(last.value))")
    }

    private static func clock(bucket index: Int) -> String {
        let minute = index * DayCurves.bucketMinutes
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// Repère et bulle de l'heure touchée, par-dessus le graphique.
private struct TouchMarker: View {
    let touch: TouchedTime
    let proxy: ChartProxy
    let plot: CGRect?
    let domain: ClosedRange<Date>
    let text: (Date) -> String
    @State private var width: CGFloat = 120

    var body: some View {
        if let date = touch.date, domain.contains(date), let plot, let offset = proxy.position(forX: date) {
            let x = plot.minX + offset
            let half = min(width, plot.width) / 2
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.4))
                    .frame(width: 1, height: plot.height)
                    .position(x: x, y: plot.midY)
                Text(text(date))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .position(x: min(max(x, plot.minX + half), plot.maxX - half), y: plot.minY + 12)
            }
            // Le doigt cache la courbe, pas la bulle : elle reste en haut.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Axe des valeurs à droite, de largeur fixe : les heures tombent au même
/// endroit sur chaque carte.
private struct MeasureYAxis: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let unit: MeasureUnit
    let domain: ClosedRange<Double>?

    func body(content: Content) -> some View {
        let axis = content.chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(unit.axis(number))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: typeSize.stacks ? nil : 52, alignment: .trailing)
                    }
                }
            }
        }
        if let domain { axis.chartYScale(domain: domain) } else { axis }
    }
}

// MARK: - Semaine, mois, année

/// Les cinq cartes d'une période, dans l'ordre du Mac : un bâton par jour, par
/// mois sur l'année. Un jour sans mesure reste un trou, jamais un zéro.
@MainActor
struct PeriodCards {
    let kind: PeriodKind
    let bars: [PeriodBar]
    let summary: PeriodSummary
    /// Grandeurs dont les jours contredisent le total de la source.
    var hidden: Set<ZendureAppAPI.Quantity> = []
    /// Faux sans consommation totale ni réseau (compte Zendure).
    var wholeHome = true

    private static let hiddenDays = String(localized: "Non affiché : les jours ne correspondent pas au total donné par Zendure.")

    var cards: [AnyView] {
        guard summary.measuredDays > 0 else { return [] }
        guard wholeHome else { return [AnyView(solar), AnyView(battery), AnyView(home)] }
        return [AnyView(battery), AnyView(home), AnyView(grid), AnyView(selfSufficiency), AnyView(solar)]
    }

    private var battery: some View {
        MeasureCard(title: "Batterie", symbol: "battery.75percent", color: Palette.battery) {
            if hidden.contains(.battery) { MeasureNote(Self.hiddenDays) } else {
            MeasureTotals(totals: [.energy(String(localized: "Chargé"), summary.chargedWh),
                                   .energy(String(localized: "Déchargé"), summary.dischargedWh)])
            PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Batterie"), color: Palette.battery, series: [
                .init(name: String(localized: "Chargé")) { $0.chargedWh.map { $0 / 1000 } },
                .init(name: String(localized: "Déchargé")) { $0.dischargedWh.map { -$0 / 1000 } },
            ])
            MeasureNote(String(localized: "Charge au-dessus de zéro, décharge en dessous."))
            }
        }
    }

    private var home: some View {
        MeasureCard(title: HomeWording.title(wholeHome), symbol: "house.fill", color: Palette.home) {
            if hidden.contains(.supplied) { MeasureNote(Self.hiddenDays) } else {
                MeasureTotals(totals: [.energy(HomeWording.total(wholeHome), summary.homeWh)])
                PeriodBarChart(kind: kind, bars: bars, title: HomeWording.series(wholeHome), color: Palette.home,
                               series: [.init(name: HomeWording.total(wholeHome)) { $0.homeWh.map { $0 / 1000 } }])
            }
            if !wholeHome { MeasureNote(HomeWording.missingMeter) }
        }
    }

    private var grid: some View {
        MeasureCard(title: "Réseau", symbol: "bolt.horizontal.fill", color: Palette.grid) {
            if let wh = summary.gridWh {
                MeasureTotals(totals: [.energy(String(localized: "Du réseau"), wh)])
                PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Réseau"), color: Palette.grid,
                               series: [.init(name: String(localized: "Du réseau")) { $0.gridWh.map { $0 / 1000 } }],
                               measured: \.gridMeasured)
                MeasureNote(String(localized: "Soutirage de la maison, hors charge secteur du SolarFlow. Les jours sans mesure du Smart CT n'ont pas de bâton."))
            } else {
                MeasureNote(String(localized: "Aucune mesure du Smart CT sur cette période."))
            }
        }
    }

    private var selfSufficiency: some View {
        MeasureCard(title: "Autosuffisance", symbol: "leaf.fill", color: .green) {
            if summary.selfSufficiency != nil {
                MeasureTotals(totals: [.rate(summary.selfSufficiency)])
                PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Autosuffisance"), color: Palette.battery,
                               series: [.init(name: String(localized: "Autosuffisance")) { $0.selfSufficiency.map { $0 * 100 } }],
                               measured: \.gridMeasured, unit: .percent, yDomain: 0...100)
                MeasureNote(String(localized: "Jours pris en compte : \(summary.selfSufficiencyDays). Le Smart CT doit avoir répondu au moins la moitié du temps mesuré."))
            } else {
                MeasureNote(String(localized: "Pas assez de mesures du Smart CT sur cette période."))
            }
        }
    }

    private var solar: some View {
        MeasureCard(title: "Production solaire", symbol: "sun.max.fill", color: Palette.solar) {
            if hidden.contains(.solar) { MeasureNote(Self.hiddenDays) } else {
                MeasureTotals(totals: [.energy(String(localized: "Produit"), summary.solarWh)])
                PeriodBarChart(kind: kind, bars: bars, title: String(localized: "Production solaire"), color: Palette.solar,
                               series: [.init(name: String(localized: "Produit")) { $0.solarWh.map { $0 / 1000 } }])
            }
        }
    }
}

/// Bâtons d'une période, kWh ou %.
struct PeriodBarChart: View {
    struct Series {
        let name: String
        /// Dans l'unité affichée ; nil sans mesure.
        let value: (PeriodBar) -> Double?
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    let kind: PeriodKind
    let bars: [PeriodBar]
    let title: String
    let color: Color
    let series: [Series]
    /// Temps mesuré qui vaut pour ces valeurs : la maison, ou le Smart CT.
    var measured: KeyPath<PeriodBar, MeasuredShare> = \.measured
    var unit = MeasureUnit.kilowattHours
    var yDomain: ClosedRange<Double>?

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let isPartial: Bool
    }

    var body: some View {
        let component: Calendar.Component = kind == .year ? .month : .day
        let points = series.flatMap { serie in
            bars.compactMap { bar in serie.value(bar).map { Point(id: "\(serie.name)-\(bar.id)", date: bar.start, value: $0,
                                                                            isPartial: bar[keyPath: measured].isPartial) } }
        }
        let first = bars.first?.start ?? Date(), last = bars.last?.start ?? first
        let end = PeriodCalendar.calendar.date(byAdding: component, value: 1, to: last) ?? last
        let summary = Self.summary(kind: kind, bars: bars, series: series, unit: unit, measured: measured)
        Chart(points) { point in
            BarMark(x: .value("Date", point.date, unit: component), y: .value(unit.symbol, point.value))
                .foregroundStyle(color.opacity(point.isPartial ? 0.35 : 1))
                .cornerRadius(2)
        }
        .chartXScale(domain: first...end)
        .chartXAxis {
            switch kind {
            case .week:
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: typeSize.stacks ? .dateTime.weekday(.narrow) : .dateTime.weekday(.abbreviated),
                                   centered: true)
                }
            case .month:
                // À midi : le quantième tombe sous le milieu de son bâton.
                AxisMarks(preset: .aligned, values: PeriodCalendar.dayTicks(bars, every: typeSize.stacks ? 10 : 5)) { _ in
                    AxisValueLabel(format: .dateTime.day())
                }
            case .year:
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
        }
        .modifier(MeasureYAxis(unit: unit, domain: yDomain))
        .frame(height: typeSize.stacks ? 280 : 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(summary)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: title, summary: summary, xTitle: String(localized: "Date"), unit: unit.symbol,
            series: series.map { serie in
                .init(name: serie.name, points: bars.compactMap { bar in
                    serie.value(bar).map { (Self.name(bar, kind, measured), $0) }
                }, isContinuous: false)
            },
            spokenValue: unit.spoken))
        if points.contains(where: \.isPartial) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.35))
                    .frame(width: 11, height: 11)
                    .accessibilityHidden(true)
                MeasureNote(String(localized: "Mesuré en partie : moins de 90 % du temps"))
            }
        }
    }

    /// Extrêmes de chaque série : « Produit : de 3,1 kilowatt-heures (lundi 14
    /// décembre) à … » ; un seul bâton : sa valeur et sa date.
    static func summary(kind: PeriodKind, bars: [PeriodBar], series: [Series], unit: MeasureUnit,
                        measured: KeyPath<PeriodBar, MeasuredShare> = \.measured) -> String {
        series.compactMap { serie -> String? in
            let known = bars.compactMap { bar in serie.value(bar).map { (name: name(bar, kind, measured), value: $0) } }
            guard let low = known.min(by: { abs($0.value) < abs($1.value) }),
                  let high = known.max(by: { abs($0.value) < abs($1.value) }) else { return nil }
            if known.count == 1 {
                return String(localized: "\(serie.name) : \(unit.spoken(low.value)) (\(low.name)).")
            }
            return String(localized: "\(serie.name) : de \(unit.spoken(low.value)) (\(low.name)) à \(unit.spoken(high.value)) (\(high.name)).")
        }
        .joined(separator: " ")
    }

    private static func name(_ bar: PeriodBar, _ kind: PeriodKind, _ measured: KeyPath<PeriodBar, MeasuredShare>) -> String {
        let name = name(bar.start, kind)
        return bar[keyPath: measured].isPartial ? String(localized: "\(name), mesuré en partie") : name
    }

    private static func name(_ date: Date, _ kind: PeriodKind) -> String {
        let style: Date.FormatStyle = kind == .year ? .dateTime.month(.wide).year()
                                                    : .dateTime.weekday(.wide).day().month(.wide)
        return date.formatted(style.locale(Locale(identifier: "fr_FR")))
    }
}
