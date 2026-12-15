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
