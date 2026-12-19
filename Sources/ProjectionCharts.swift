import Charts
import SwiftUI
import ZendureCore

/// Couleurs et noms des flux d'une projection, partagés par le graphique de
/// flux, les barres de bilan et leur légende.
enum ProjectionFlow: Int, CaseIterable, Identifiable {
    case solarToHome, batteryToHome, grid, solarToBattery, surplus

    var id: Int { rawValue }

    var color: Color {
        switch self {
        case .solarToHome: EnergyPalette.solar
        case .batteryToHome: EnergyPalette.battery
        case .grid: EnergyPalette.grid
        case .solarToBattery: EnergyPalette.battery.opacity(0.45)
        case .surplus: EnergyPalette.solar.opacity(0.35)
        }
    }

    var name: String {
        switch self {
        case .solarToHome: String(localized: "Soleil → maison")
        case .batteryToHome: String(localized: "Batterie → maison")
        case .grid: String(localized: "Réseau → maison")
        case .solarToBattery: String(localized: "Soleil → batterie")
        case .surplus: String(localized: "Soleil en trop")
        }
    }

    func watts(_ step: EnergyForecast.Step) -> Double {
        switch self {
        case .solarToHome: step.solarToHomeWatts
        case .batteryToHome: step.batteryToHomeWatts
        case .grid: step.gridWatts
        case .solarToBattery: step.solarToBatteryWatts
        case .surplus: step.surplusWatts
        }
    }

    func energyWh(_ balance: EnergyForecast.Balance) -> Double {
        switch self {
        case .solarToHome: balance.solarToHomeWh
        case .batteryToHome: balance.batteryToHomeWh
        case .grid: balance.gridWh
        case .solarToBattery: balance.solarToBatteryWh
        case .surplus: balance.surplusWh
        }
    }

    /// Au-dessus de l'axe : ce qui alimente la maison. En dessous : où part
    /// le soleil que la maison ne consomme pas.
    static let toHome: [ProjectionFlow] = [.solarToHome, .batteryToHome, .grid]
    static let spareSun: [ProjectionFlow] = [.solarToBattery, .surplus]
}

/// Flux d'énergie au quart d'heure, en aires empilées : au-dessus de l'axe
/// d'où vient l'énergie de la maison, en dessous où part le surplus solaire.
struct FlowChart: View, Equatable {
    let steps: [EnergyForecast.Step]
    let domain: ClosedRange<Date>
    var axisHours = 3
    let hover: HoverState

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.steps == rhs.steps && lhs.domain == rhs.domain && lhs.axisHours == rhs.axisHours
            && lhs.hover === rhs.hover
    }

    private struct Band: Identifiable {
        let id: Int
        let flow: ProjectionFlow
        let date: Date
        let lower: Double
        let upper: Double
    }

    var body: some View {
        let bands = Self.bands(steps)
        Chart {
            ForEach(bands) { band in
                AreaMark(x: .value("Heure", band.date),
                         yStart: .value("kW", band.lower), yEnd: .value("kW", band.upper),
                         series: .value("Flux", band.flow.name))
                    .foregroundStyle(band.flow.color)
            }
            RuleMark(y: .value("kW", 0))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 0.75))
        }
        .chartXScale(domain: domain)
        .chartXAxis { DayChartLayout.hourAxis(every: axisHours) }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        DayChartLayout.yLabel("\(Self.format(abs(number))) kW")
                    }
                }
            }
        }
        .modifier(SharedHover(hover: hover, domain: domain, stepMinutes: 15, text: valueText(at:)))
        .frame(height: 220)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: String(localized: "Flux d'énergie prévus"), xTitle: String(localized: "Heure"), unit: "kW",
            series: ProjectionFlow.allCases.map { flow in
                .init(name: flow.name, points: steps.map { (HourLabel.text($0.date), flow.watts($0) / 1000) })
            }))
    }

    /// Bandes empilées en kW : les flux vers la maison au-dessus de zéro, le
    /// soleil en trop en dessous.
    private static func bands(_ steps: [EnergyForecast.Step]) -> [Band] {
        var result: [Band] = []
        result.reserveCapacity(steps.count * ProjectionFlow.allCases.count)
        for step in steps {
            var top = 0.0
            for flow in ProjectionFlow.toHome {
                let value = flow.watts(step) / 1000
                result.append(Band(id: result.count, flow: flow, date: step.date, lower: top, upper: top + value))
                top += value
            }
            var bottom = 0.0
            for flow in ProjectionFlow.spareSun {
                let value = flow.watts(step) / 1000
                result.append(Band(id: result.count, flow: flow, date: step.date,
                                   lower: bottom - value, upper: bottom))
                bottom -= value
            }
        }
        return result
    }

    private func valueText(at date: Date) -> String {
        guard let step = steps.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
              abs(step.date.timeIntervalSince(date)) <= 900 else { return "—" }
        let parts = ProjectionFlow.allCases.compactMap { flow -> String? in
            let watts = flow.watts(step)
            return watts >= 10 ? "\(flow.name) \(Format.watts(watts))" : nil
        }
        return parts.isEmpty ? Format.watts(0) : parts.joined(separator: " · ")
    }

    static func format(_ value: Double) -> String {
        value < 10 && value != value.rounded()
            ? value.formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(0)))
    }
}

/// Bilan de la projection en deux barres : d'où vient ce que la maison
/// consomme, et où va ce que le soleil produit.
struct BalanceBars: View, Equatable {
    let balance: EnergyForecast.Balance

    private struct Segment: Identifiable {
        let id: Int
        let row: String
        let flow: ProjectionFlow
        let start: Double
        let end: Double
    }

    var body: some View {
        let consumption = String(localized: "Consommation")
        let production = String(localized: "Production")
        let segments = Self.segments(row: consumption, flows: ProjectionFlow.toHome, balance: balance, offset: 0)
            + Self.segments(row: production, flows: [.solarToHome] + ProjectionFlow.spareSun,
                            balance: balance, offset: 10)
        let widest = max(balance.homeWh, balance.solarWh, 1) / 1000
        Chart(segments) { segment in
            BarMark(xStart: .value("kWh", segment.start), xEnd: .value("kWh", segment.end),
                    y: .value("Bilan", segment.row), height: .ratio(0.62))
                .foregroundStyle(segment.flow.color)
                .annotation(position: .overlay) {
                    if segment.end - segment.start >= widest * 0.12 {
                        Text(verbatim: Format.kilowattHours((segment.end - segment.start) * 1000))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: "\(FlowChart.format(number)) kWh").monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks { _ in AxisValueLabel() }
        }
        .frame(height: 96)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(ProjectionFlow.allCases
            .map { "\($0.name) \(Format.kilowattHours($0.energyWh(balance)))" }
            .joined(separator: ", ")))
    }

    private static func segments(row: String, flows: [ProjectionFlow], balance: EnergyForecast.Balance,
                                 offset: Int) -> [Segment] {
        var start = 0.0
        return flows.enumerated().map { index, flow in
            let value = flow.energyWh(balance) / 1000
            defer { start += value }
            return Segment(id: offset + index, row: row, flow: flow, start: start, end: start + value)
        }
    }
}

/// Légende des flux, dans l'ordre du graphique.
struct FlowLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach(ProjectionFlow.allCases) { flow in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(flow.color)
                        .frame(width: 12, height: 8)
                    Text(verbatim: flow.name).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Jauge circulaire d'un ratio (autosuffisance, solaire utilisé).
struct RatioGauge: View {
    let value: Double?
    let tint: Color

    var body: some View {
        Gauge(value: value ?? 0) {
            EmptyView()
        } currentValueLabel: {
            Text(verbatim: value.map { "\(Int(($0 * 100).rounded()))" } ?? "—")
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(tint)
    }
}

/// Le graphique principal de Projections : le niveau de batterie projeté,
/// sur fond des moments où le soleil charge et où le réseau prend le relais,
/// avec les repères « pleine » et « réserve ». Quand un appareil est ajouté,
/// un clic ou un glissé sur le graphique le place dans la journée.
struct DayStoryChart: View, Equatable {
    struct Marker: Equatable {
        let date: Date
        let level: Double
        let label: String
    }

    struct Appliance: Equatable {
        let start: Date
        let end: Date
        let systemImage: String
    }

    let levels: [ChartPoint]
    /// Niveau de la situation actuelle, quand le scénario s'en écarte.
    let reference: [ChartPoint]
    let steps: [EnergyForecast.Step]
    let floor: Double
    let ceiling: Double
    let markers: [Marker]
    let appliance: Appliance?
    let domain: ClosedRange<Date>
    let axisHours: Int
    /// Appelé avec l'heure cliquée, quand un appareil est à placer.
    var onPlace: ((Date) -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.levels == rhs.levels && lhs.reference == rhs.reference && lhs.steps == rhs.steps
            && lhs.floor == rhs.floor && lhs.ceiling == rhs.ceiling && lhs.markers == rhs.markers
            && lhs.appliance == rhs.appliance && lhs.domain == rhs.domain && lhs.axisHours == rhs.axisHours
    }

    /// Qui alimente la maison pendant une plage.
    enum Source: Equatable {
        case sun, battery, grid

        var systemImage: String {
            switch self {
            case .sun: "sun.max.fill"
            case .battery: "battery.75percent"
            case .grid: "bolt.horizontal.fill"
            }
        }

        var color: Color {
            switch self {
            case .sun: EnergyPalette.solar
            case .battery: EnergyPalette.battery
            case .grid: EnergyPalette.grid
            }
        }
    }

    private struct Band: Identifiable {
        let id: Int
        let start: Date
        let end: Date
        let source: Source
    }

    /// Qui alimente la maison à ce pas : le réseau dès qu'il est sollicité,
    /// sinon la batterie quand elle se décharge, sinon le soleil.
    static func source(of step: EnergyForecast.Step) -> Source {
        if step.gridWatts > 50 { return .grid }
        if step.batteryToHomeWatts > 50 { return .battery }
        return .sun
    }

    /// Plages contiguës d'une même source.
    private var bands: [Band] {
        var bands: [Band] = []
        var current: (start: Date, end: Date, source: Source)?
        for step in steps {
            let end = step.date.addingTimeInterval(900)
            let source = Self.source(of: step)
            if let open = current, source == open.source, open.end == step.date {
                current?.end = end
            } else {
                if let open = current {
                    bands.append(Band(id: bands.count, start: open.start, end: open.end, source: open.source))
                }
                current = (step.date, end, source)
            }
        }
        if let open = current {
            bands.append(Band(id: bands.count, start: open.start, end: open.end, source: open.source))
        }
        return bands
    }

    var body: some View {
        let fill = LinearGradient(colors: [EnergyPalette.battery.opacity(0.35), EnergyPalette.battery.opacity(0.05)],
                                  startPoint: .top, endPoint: .bottom)
        Chart {
            // Soleil : aplat jaune. Batterie : pas de fond (la courbe de
            // niveau, qui descend, le dit). Réseau : hachures (dessinées en
            // fond, voir chartBackground). Le sens ne repose pas sur la
            // teinte seule : chaque plage porte aussi son icône.
            ForEach(bands) { band in
                RectangleMark(xStart: .value("Début", band.start), xEnd: .value("Fin", band.end),
                              yStart: .value("Bas", 0), yEnd: .value("Haut", 100))
                    .foregroundStyle(band.source == .sun ? EnergyPalette.solar.opacity(0.22) : Color.clear)
                    .annotation(position: .overlay, alignment: .top) {
                        if band.end.timeIntervalSince(band.start) >= 45 * 60 {
                            Image(systemName: band.source.systemImage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(band.source.color)
                                .padding(.top, 6)
                                .accessibilityHidden(true)
                        }
                    }
            }
            RuleMark(y: .value("Réserve", floor))
                .foregroundStyle(Color.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
            RuleMark(y: .value("Plafond", ceiling))
                .foregroundStyle(Color.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
            ForEach(Array(reference.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Heure", point.date), y: .value("%", point.value),
                         series: .value("Série", "reference"))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
            ForEach(Array(levels.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Heure", point.date), yStart: .value("Zéro", 0),
                         yEnd: .value("%", point.value), series: .value("Série", "level"))
                    .foregroundStyle(fill)
                LineMark(x: .value("Heure", point.date), y: .value("%", point.value),
                         series: .value("Série", "level"))
                    .foregroundStyle(EnergyPalette.battery)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
            if let appliance {
                RectangleMark(xStart: .value("Début", appliance.start), xEnd: .value("Fin", appliance.end),
                              yStart: .value("Bas", 0), yEnd: .value("Haut", 100))
                    .foregroundStyle(EnergyPalette.home.opacity(0.18))
                    .annotation(position: .overlay, alignment: .top) {
                        Image(systemName: appliance.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(EnergyPalette.home, in: Circle())
                            .padding(.top, 4)
                    }
            }
            ForEach(Array(markers.enumerated()), id: \.offset) { _, marker in
                PointMark(x: .value("Heure", marker.date), y: .value("%", marker.level))
                    .foregroundStyle(EnergyPalette.battery)
                    .symbolSize(70)
                    .annotation(position: marker.level > 50 ? .bottom : .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(verbatim: marker.label)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.regularMaterial, in: Capsule())
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...100)
        .chartXAxis { DayChartLayout.hourAxis(every: axisHours) }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) { DayChartLayout.yLabel("\(Int(number)) %") }
                }
            }
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let plot = proxy.plotFrame {
                    let frame = geometry[plot]
                    ForEach(bands.filter { $0.source == .grid }) { band in
                        if let x0 = proxy.position(forX: band.start), let x1 = proxy.position(forX: band.end) {
                            GridHatch()
                                .frame(width: max(x1 - x0, 1), height: frame.height)
                                .position(x: frame.minX + (x0 + x1) / 2, y: frame.midY)
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let onPlace {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            guard let plot = proxy.plotFrame else { return }
                            let x = drag.location.x - geometry[plot].origin.x
                            if let date: Date = proxy.value(atX: x) { onPlace(date) }
                        })
                        .onHover { inside in
                            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                } else {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plot = proxy.plotFrame else { return }
                            let x = location.x - geometry[plot].origin.x
                            if let date: Date = proxy.value(atX: x), domain.contains(date) {
                                MainNavigation.shared.showSun(at: date)
                            }
                        }
                        .pointerStyle(.link)
                        .help(Text("Cliquez pour voir ce moment dans Soleil"))
                }
            }
        }
        .frame(height: 260)
        .accessibilityChartDescriptor(ChartDescriptor(
            title: String(localized: "Niveau de batterie projeté"), xTitle: String(localized: "Heure"), unit: "%",
            series: [.init(name: String(localized: "Niveau projeté"),
                           points: levels.map { (HourLabel.text($0.date), $0.value) })]))
    }
}

/// Hachures du réseau : fond orange léger et traits obliques, distinctes de
/// l'aplat solaire même pour qui confond les teintes.
struct GridHatch: View {
    var body: some View {
        ZStack {
            Rectangle().fill(EnergyPalette.grid.opacity(0.10))
            HatchLines().stroke(EnergyPalette.grid.opacity(0.55), lineWidth: 1.2)
        }
        .clipped()
        .allowsHitTesting(false)
    }

    private struct HatchLines: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            var x = rect.minX - rect.height
            while x < rect.maxX {
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += 8
            }
            return path
        }
    }
}
