import SwiftUI
import ZendureCore

@main
struct ZendureMonitorApp: App {
    @StateObject private var monitor = Monitor()
    @StateObject private var history = HistoryService()
    init() {
        // Sparkle's own SwiftUI recipe: create the updater in the App's init,
        // which always runs at launch (unlike an adaptor's
        // applicationDidFinishLaunching, observed not to fire on every launch
        // of this menu-bar app).
        Updater.start()
    }

    var body: some Scene {
        MenuBarExtra {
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

        // Window scenes are single-instance: a deep link (`zendure-monitor://…`)
        // opens or focuses the matching window, never a second copy.
        // Their ⌘1/⌘2/⌘3 shortcuts appear on their items in the Window menu.
        Window("Tableau de bord", id: "dashboard") {
            DashboardView()
                .environmentObject(monitor)
        }
        .defaultSize(width: 820, height: 720)
        .keyboardShortcut("1", modifiers: .command)
        .handlesExternalEvents(matching: ["dashboard"])
        .commands { AppCommands(monitor: monitor) }

        Window("Historique", id: "history") {
            HistoryView()
                .environmentObject(history)
                .environmentObject(monitor)
                .onOpenURL { url in
                    if let link = DeepLink.parse(url) { HistoryNavigation.shared.show(link) }
                }
        }
        .defaultSize(width: 820, height: 720)
        .keyboardShortcut("2", modifiers: .command)
        .handlesExternalEvents(matching: ["history"])

        Window("SunRoad", id: "sunroad") {
            SunRoadView()
                .environmentObject(monitor)
        }
        // Dimensionnée pour tenir en entier sur un portable 13" (1710×1026
        // points utiles) : scène ≥ 1000 pt + panneau latéral 332 pt.
        .defaultSize(width: 1400, height: 980)
        .keyboardShortcut("3", modifiers: .command)
        .handlesExternalEvents(matching: ["sunroad"])
    }
}

/// Menu bar commands (visible while a window is open: the app is LSUIElement
/// and only switches to `.regular` with a window, see WindowPolicy).
struct AppCommands: Commands {
    let monitor: Monitor

    var body: some Commands {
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
    }
}

/// L'app est LSUIElement : tant qu'au moins une fenêtre (tableau de bord,
/// Soleil…) est ouverte, elle doit apparaître dans le Dock et Cmd-Tab.
/// Compteur partagé pour ne repasser en .accessory qu'à la dernière fermeture.
@MainActor
enum WindowPolicy {
    private static var openWindows = 0

    static func retain() {
        openWindows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func release() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 {
            NSApp.setActivationPolicy(.accessory)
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
            if let color = gridStatusColor(state), let tinted = Self.tintedSymbol(symbol, color: color) {
                // Icône colorée : vert en autoconsommation, orange quand la
                // maison tire du réseau. Une image non-template est la seule
                // façon de garder la couleur dans la barre de menu.
                HStack(spacing: 4) {
                    Image(nsImage: tinted)
                    if !text.isEmpty { Text(text) }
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

    /// Couleur de l'icône selon l'origine de l'électricité de la maison —
    /// nil sans Smart CT : sans compteur, le soutirage réseau est inconnu et
    /// l'icône reste monochrome.
    private func gridStatusColor(_ state: DeviceState) -> NSColor? {
        guard let ct = monitor.ctReport else { return nil }
        return EnergyMath.isDrawingFromGrid(ctTotal: ct.totalPower, gridIn: state.gridInputPower)
            ? .systemOrange : .systemGreen
    }

    private static func tintedSymbol(_ name: String, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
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
