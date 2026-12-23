import Foundation
import ZendureCore

/// Instantané partagé avec le widget.
extension Monitor {
    // MARK: - Widget

    func publishWidgetSnapshot(_ state: DeviceState) {
        widgets.writeSnapshot(WidgetSnapshot(
            capturedAt: state.updatedAt,
            solarInputPower: state.solarInputPower,
            electricLevel: state.electricLevel,
            outputHomePower: state.outputHomePower,
            batteryFlow: state.batteryFlow,
            energyTodayWh: energyTodayWh,
            solarHistory: Array(solarHistory.suffix(24)),
            dailyEnergy: dailyEnergy.map { WidgetSnapshot.DayWh(day: $0.day, wh: $0.wh) },
            todaySolarHourly: mergedTodayCurves.solar.hourlyMeans,
            todayHomeHourly: mergedTodayCurves.home.hourlyMeans,
            kwhPrice: kwhPrice,
            co2GramsPerKWh: co2Factor
        ))
        // Widgets refresh on their own timeline; a reload every 2 min keeps
        // them reasonably fresh without hammering WidgetKit's budget.
        if now().timeIntervalSince(lastWidgetReload) >= 120 {
            lastWidgetReload = now()
            widgets.reloadAllTimelines()
        }
    }
}
