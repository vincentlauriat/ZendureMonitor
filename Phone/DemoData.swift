import Foundation
import ZendureCore

/// Installation fictive (deux SolarFlow, Smart CT) pour les captures et la
/// démonstration : midi de printemps, batterie en charge, un peu d'export.
enum DemoData {
    static let now = CollectorNow(
        ts: Int(Date().timeIntervalSince1970), age: 2,
        solar: 1840, home: 520, battery: -1100, soc: 68, gridToHome: 0, ct: -220,
        outputHome: 740, gridIn: 0, packs: 4,
        devices: [
            .init(solar: 980, outputHome: 400, gridIn: 0, packIn: 0, packOut: 580, soc: 70, packs: 2),
            .init(solar: 860, outputHome: 340, gridIn: 0, packIn: 0, packOut: 520, soc: 66, packs: 2),
        ],
        lastError: nil)

    /// Journée jusqu'à 13 h : soleil en cloche, maison de fond, réseau la nuit.
    static func curves() -> DayCurves {
        var day = DayCurves(day: DayKey.string(from: Date()))
        let start = Calendar.current.startOfDay(for: Date())
        for minute in stride(from: 0, through: 13 * 60, by: 5) {
            let hour = Double(minute) / 60
            let solar = max(0, sin((hour - 7) / 12 * .pi)) * 2100
            let peaks: Double = (hour > 6.5 && hour < 8.5 ? 900 : 0) + (hour > 11.5 ? 250 : 0)
            let home: Double = 300 + peaks
            let fromBattery: Double = solar < home ? min(home - solar, 600) : 0
            let grid: Double = max(0, home - solar - fromBattery)
            let battery: Double = solar > home ? -min(solar - home, 1200) : fromBattery
            day.ingest(.init(solar: solar, home: home, battery: battery,
                             soc: 30 + hour * 3, gridToHome: grid),
                       at: start.addingTimeInterval(Double(minute) * 60),
                       minuteOfDay: minute, maxDt: 600)
        }
        return day
    }
}

extension DemoData {
    /// Jours passés fictifs : production en cloche sur la saison, maison stable.
    static func totals(days: [String]) -> [DayTotals] {
        days.enumerated().map { index, day in
            let solar = 6000 + 2500 * sin(Double(index) * 0.7)
            let home = 7200 + 600 * cos(Double(index) * 1.3)
            let grid = max(300, home - solar * 0.85)
            return DayTotals(day: day, solarWh: solar, homeWh: home, chargedWh: solar * 0.45,
                             dischargedWh: solar * 0.4, gridToHomeWh: grid, homeSlots: 288,
                             gridSamples: 5000, matchedHomeWh: home, matchedGridWh: grid,
                             matchedSlots: 288)
        }
    }
}
