import SwiftUI
import ZendureCore

@main
struct ZendureMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var monitor = Monitor()
    @StateObject private var history = HistoryService()
    /// Menu-bar extra shown (Settings → Menu Bar); the Dock and the main
    /// window keep the app reachable when it is hidden.
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    init() {
        // Sparkle's own SwiftUI recipe: create the updater in the App's init,
        // which always runs at launch (unlike an adaptor's
        // applicationDidFinishLaunching, observed not to fire on every launch
        // of this menu-bar app).
        Updater.start()
        // 2.x panel card toggles → 3.0 panel rows (once, keeps the old keys).
        PanelRows.migrate(.standard)
    }

    var body: some Scene {
        // First window scene: the one macOS reopens from the Dock. Suppressed
        // at launch, the app delegate opens it unless launched at login.
        Window("Zendure Monitor", id: MainNavigation.windowID) {
            MainWindowView()
                .environmentObject(monitor)
                .environmentObject(history)
        }
        .defaultSize(width: 1040, height: 720)
        .defaultLaunchBehavior(.suppressed)
        // Deep links (widget, Shortcuts, `open`): the 2.x window names now
        // open the matching section here.
        .handlesExternalEvents(matching: ["dashboard", "history", "sunroad"])
        .commands { AppCommands(monitor: monitor) }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuView()
                .environmentObject(monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(monitor)
        }

        // 2.x windows, still reachable during the 3.0 beta (Window menu).
        // They no longer take deep links or ⌘1–⌘3, and never open by
        // themselves at launch (silent login launch).
        Window("Tableau de bord", id: "dashboard") {
            DashboardView()
                .environmentObject(monitor)
        }
        .defaultSize(width: 820, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        Window("Historique", id: "history") {
            HistoryView()
                .environmentObject(history)
                .environmentObject(monitor)
        }
        .defaultSize(width: 820, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        Window("SunRoad", id: "sunroad") {
            SunRoadView()
                .environmentObject(monitor)
        }
        // Dimensionnée pour tenir en entier sur un portable 13" (1710×1026
        // points utiles) : scène ≥ 1000 pt + panneau latéral 332 pt.
        .defaultSize(width: 1400, height: 980)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
    }
}

/// Menu bar commands: sections (⌘1–⌘4), refresh, CSV export, updates.
struct AppCommands: Commands {
    let monitor: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // The app delegate and the menu-bar panel open the main window
        // through MainNavigation, which needs this scene action.
        let _ = MainNavigation.shared.register(openWindow)
        CommandGroup(after: .appInfo) {
            Button("Rechercher des mises à jour…") { Updater.checkForUpdates() }
        }
        CommandGroup(replacing: .importExport) {
            Button("Exporter l'historique CSV…") { HistoryExport.present(monitor: monitor) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button("Actualiser") { monitor.restart() }
                .keyboardShortcut("r", modifiers: .command)
        }
        CommandMenu("Aller") {
            ForEach(MainSection.allCases, id: \.self) { section in
                Button(section.title) { MainNavigation.shared.show(section) }
                    .keyboardShortcut(section.shortcut, modifiers: .command)
            }
        }
        CommandGroup(before: .windowList) {
            Button("Zendure Monitor") { MainNavigation.shared.openMainWindow() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        content
            // Une seule phrase pour VoiceOver : la couleur de l'icône et les
            // abréviations (⌂, W) ne se lisent pas.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenSummary)
    }

    @ViewBuilder
    private var content: some View {
        if monitor.offlineAlert {
            // Appareil injoignable au-delà du seuil : état d'alerte franc,
            // plus visible que le simple grisage du panneau.
            let image = Image(systemName: "exclamationmark.triangle.fill")
            Text("\(image) \(String(localized: "hors ligne"))")
        } else if let state = monitor.state {
            let symbol = state.solarInputPower > 0 ? "sun.max.fill" : "sun.min"
            let text = segments(state).joined(separator: "  ")
            if let badge = gridBadge(state) {
                // Soleil en symbole template (la barre de menu le recolore :
                // clair, sombre, sélection) + pastille colorée dont la FORME
                // porte aussi l'état : feuille verte en autoconsommation,
                // éclair orange quand la maison tire du réseau. Une image
                // non-template est la seule façon de garder la couleur.
                HStack(spacing: 1) {
                    Image(systemName: symbol)
                    Image(nsImage: badge)
                    if !text.isEmpty { Text(verbatim: " \(text)") }
                }
            } else {
                let image = Image(systemName: symbol)
                Text(text.isEmpty ? "\(image)" : "\(image) \(text)")
            }
        } else {
            let image = Image(systemName: "sun.max.trianglebadge.exclamationmark")
            Text("\(image) — W")
        }
    }

    /// Résumé lu par VoiceOver : toutes les valeurs connues, quel que soit
    /// ce que la barre affiche, et l'origine de l'électricité de la maison.
    private var spokenSummary: String {
        if monitor.offlineAlert {
            return String(localized: "Zendure Monitor : installation hors ligne")
        }
        guard let state = monitor.state else {
            return String(localized: "Zendure Monitor : pas encore de données")
        }
        var parts = [String(localized: "solaire \(Format.watts(state.solarInputPower))")]
        if let soc = state.electricLevel {
            parts.append(String(localized: "batterie \(Int(soc)) %"))
        }
        parts.append(String(localized: "maison \(Format.watts(state.outputHomePower))"))
        if let ct = monitor.ctReport {
            parts.append(EnergyMath.isDrawingFromGrid(ctTotal: ct.totalPower, gridIn: state.gridInputPower)
                         ? String(localized: "la maison tire du réseau")
                         : String(localized: "la maison vit sur son solaire et sa batterie"))
        }
        return String(localized: "Zendure Monitor : \(parts.joined(separator: ", "))")
    }

    /// Pastille d'origine de l'électricité de la maison — nil sans Smart CT :
    /// sans compteur, le soutirage réseau est inconnu et seul le soleil
    /// (template) s'affiche.
    private func gridBadge(_ state: DeviceState) -> NSImage? {
        guard let ct = monitor.ctReport else { return nil }
        let drawing = EnergyMath.isDrawingFromGrid(ctTotal: ct.totalPower, gridIn: state.gridInputPower)
        return drawing
            ? Self.badge("bolt.fill", color: .systemOrange)
            : Self.badge("leaf.fill", color: .systemGreen)
    }

    private static func badge(_ name: String, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        image.isTemplate = false
        return image
    }

    /// Menu bar segments per the visibility settings ("Barre de menu" section).
    private func segments(_ state: DeviceState) -> [String] {
        var parts: [String] = []
        if monitor.showSolarInBar {
            parts.append(Format.wattsCompact(state.solarInputPower))
        }
        if monitor.showBatteryInBar, let soc = state.electricLevel {
            parts.append("\(Int(soc)) %")
        }
        if monitor.showHomeInBar {
            parts.append("⌂ \(Format.wattsCompact(state.outputHomePower))")
        }
        return parts
    }
}
