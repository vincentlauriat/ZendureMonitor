import AppKit
import SwiftUI
import ZendureCore

/// Selected section of the main window and the way to bring that window
/// forward from anywhere: menu commands, deep links, the menu-bar panel, the
/// Dock and the app delegate (which has no SwiftUI environment).
@MainActor
final class MainNavigation: ObservableObject {
    static let shared = MainNavigation()

    /// Persisted under `MainSection.defaultsKey`: the window reopens on the
    /// section it was left on.
    @Published var section: MainSection {
        didSet { UserDefaults.standard.set(section.rawValue, forKey: MainSection.defaultsKey) }
    }

    /// Instant the Sun section is asked to show (from a chart hour); the
    /// section clears it once applied.
    @Published var sunDate: Date?

    /// `openWindow` of the SwiftUI scene graph, registered by the app commands
    /// (built at launch, whatever windows are shown).
    private var openWindow: OpenWindowAction?
    /// An open request that arrived before `openWindow` was registered.
    private var pendingOpen = false

    static let windowID = "main"

    private init() {
        section = MainSection.stored(in: .standard)
    }

    func register(_ action: OpenWindowAction) {
        openWindow = action
        if pendingOpen {
            pendingOpen = false
            // Outside the view update that registered the action.
            DispatchQueue.main.async { self.openMainWindow() }
        }
    }

    /// Shows the main window (opening it if closed) and activates the app.
    func openMainWindow() {
        guard let openWindow else {
            pendingOpen = true
            return
        }
        openWindow(id: Self.windowID)
        NSApp.activate()
    }

    /// Selects `section` and brings the main window forward.
    func show(_ section: MainSection) {
        self.section = section
        openMainWindow()
    }

    /// Opens the Sun section at `date`, replayed or forecast.
    func showSun(at date: Date) {
        sunDate = date
        show(.sun)
    }

    /// Routes a `zendure-monitor://` link: the 2.x window names open the
    /// section replacing them; `history/day` also selects that day.
    func handle(_ link: DeepLink) {
        if case .history = link { HistoryNavigation.shared.show(link) }
        section = MainSection(link)
    }
}

extension MainSection {
    var title: LocalizedStringKey {
        switch self {
        case .now: "Maintenant"
        case .energy: "Mesures"
        case .projections: "Projections"
        case .history: "Historique"
        case .sun: "Soleil"
        case .devices: "Appareils"
        }
    }

    var systemImage: String {
        switch self {
        case .now: "gauge.with.needle"
        case .energy: "chart.xyaxis.line"
        case .projections: "chart.line.uptrend.xyaxis"
        case .history: "calendar"
        case .sun: "sun.horizon.fill"
        case .devices: "battery.100percent.bolt"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .now: "1"
        case .energy: "2"
        case .projections: "3"
        case .history: "4"
        case .sun: "5"
        case .devices: "6"
        }
    }
}
