import Foundation

/// Sections of the main window sidebar. Raw values are persisted under
/// `defaultsKey`: keep them stable.
public enum MainSection: String, CaseIterable, Sendable {
    /// `energy` is the Measurements screen (raw value kept from 3.0 beta 1,
    /// where it held both histories); `history` is the Zendure account history;
    /// `projections` is the next 24 hours (flows, then storage).
    case now, energy, projections, history, sun, devices

    /// UserDefaults key holding the selected section (restored on launch).
    public static let defaultsKey = "mainSection"

    /// Section a `zendure-monitor://` link opens: the 2.x window names map
    /// onto the screens that replace them.
    public init(_ link: DeepLink) {
        switch link {
        case .dashboard: self = .now
        case .history: self = .energy
        case .sunroad: self = .sun
        }
    }

    /// The stored section, or Now when nothing (or an unknown value) is stored.
    public static func stored(in defaults: UserDefaults) -> MainSection {
        defaults.string(forKey: defaultsKey).flatMap(MainSection.init(rawValue:)) ?? .now
    }
}

/// Rows of the menu-bar panel, each shown or hidden by a UserDefaults bool
/// (default true). The Settings toggles for them live in Settings → Menu Bar.
public enum PanelRows {
    public static let solarKey = "panelShowSolar"
    public static let batteryKey = "panelShowBattery"
    public static let homeKey = "panelShowHome"
    public static let gridKey = "panelShowGrid"
    public static let flowKey = "panelShowFlow"

    /// 2.x card toggles carried over to the row that replaces them. The grid
    /// row is new (no 2.x card) and the history card has no row.
    static let legacyKeys: [(old: String, new: String)] = [
        ("showSolarCard", solarKey),
        ("showBatteryCard", batteryKey),
        ("showConsumptionCard", homeKey),
        ("showFlowsCard", flowKey),
    ]

    /// Copies each 2.x card choice to its row key, only while the row key has
    /// never been written: a later change of the row wins, and the old keys
    /// stay in place (a 2.x downgrade still reads them).
    public static func migrate(_ defaults: UserDefaults) {
        for (old, new) in legacyKeys where defaults.object(forKey: new) == nil {
            if let value = defaults.object(forKey: old) as? Bool {
                defaults.set(value, forKey: new)
            }
        }
    }
}
