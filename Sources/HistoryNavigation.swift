import Foundation
import ZendureCore

/// Hands a day requested by a `zendure-monitor://history/day?date=` link to
/// the Day view, which may not exist yet when the link arrives (other tab or
/// scale shown): it picks `pendingDay` up when it appears, then clears it.
@MainActor
final class HistoryNavigation: ObservableObject {
    static let shared = HistoryNavigation()

    @Published var pendingDay: String?

    /// Shows the Measures tab at the Day scale for `day`; without a day the
    /// window keeps the tab and scale the user left it on.
    func show(_ link: DeepLink) {
        guard case .history(let day?) = link else { return }
        // Same keys as HistoryView (`historyTab`) and DayCurvesView
        // (`measuresScale`): @AppStorage picks the change up.
        UserDefaults.standard.set("day", forKey: "historyTab")
        UserDefaults.standard.set("day", forKey: "measuresScale")
        pendingDay = day
    }
}
