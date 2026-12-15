import AppIntents
import SwiftUI
import ZendureCore

@main
struct ZendureMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var monitor = Monitor()
    @StateObject private var history = HistoryService()
    /// Projection de la situation actuelle : vit autant que l'app, fenêtres
    /// fermées comprises (voir ProjectionService).
    @StateObject private var projections: ProjectionService
    /// Menu-bar extra shown (Settings → Menu Bar); the Dock and the main
    /// window keep the app reachable when it is hidden.
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    init() {
        // The read-only App Intents (Sources/Intents) read this same Monitor:
        // built here so it can be registered before any intent runs.
        let monitor = Monitor()
        _monitor = StateObject(wrappedValue: monitor)
        let projections = ProjectionService(monitor: monitor)
        projections.start()
        _projections = StateObject(wrappedValue: projections)
        AppDependencyManager.shared.add(dependency: monitor)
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
                .environmentObject(projections)
        }
        .defaultSize(width: 1040, height: 720)
        // Its Window-menu item (added by SwiftUI) takes ⌘0.
        .keyboardShortcut("0", modifiers: .command)
        // Presented by SwiftUI at launch (the app delegate's
        // didFinishLaunching proved unreliable here); MainWindowView closes
        // it right away when macOS launched the app as a login item.
        .defaultLaunchBehavior(.presented)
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
                // Avancé : connexion / déconnexion du compte Zendure.
                .environmentObject(history)
        }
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
    }
}

struct MenuBarLabel: View {
    @ObservedObject var monitor: Monitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        content
            // Le libellé est rendu dès le lancement, même quand l'app démarre
            // en arrière-plan (les commandes, elles, ne sont construites qu'à
            // l'activation) : il enregistre l'ouverture de la fenêtre
            // principale pour que l'app delegate puisse l'ouvrir.
            .onAppear { MainNavigation.shared.register(openWindow) }
            // Une seule phrase pour VoiceOver : la couleur de l'icône et les
            // abréviations (⌂, W) ne se lisent pas.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenSummary)
    }

    @ViewBuilder
    private var content: some View {
        let text = labelText
        if let glyph = Self.glyph(symbol: sunSymbol, state: glyphState) {
            // Une seule image composée (soleil + pastille) suivie du texte,
            // dans un HStack comme en 2.5 : une image non-template insérée
            // DANS un Text n'est pas affichée par la barre de menu, et un
            // HStack de deux images n'en montrait qu'une.
            HStack(spacing: 4) {
                Image(nsImage: glyph)
                if !text.isEmpty { Text(verbatim: text) }
            }
        } else {
            let image = Image(systemName: sunSymbol)
            Text(text.isEmpty ? "\(image)" : "\(image) \(text)")
        }
    }

    /// État porté par la couleur ET la forme de la pastille de l'icône.
    enum GlyphState: Equatable {
        /// Pas de Smart CT : origine de l'électricité inconnue, soleil neutre.
        case neutral
        /// Le solaire couvre la maison et il en reste : vert, feuille.
        case surplus
        /// Autoconsommation sur la batterie, qui se vide : bleu, batterie.
        case battery
        /// La maison tire du réseau : orange, éclair.
        case drawingFromGrid
        /// Hors ligne, données périmées ou injoignables : rouge, point d'exclamation.
        case problem
    }

    private var glyphState: GlyphState {
        let status = ConnectionStatus(monitor: monitor)
        if monitor.offlineAlert || status.isStale || (monitor.state == nil && monitor.lastError != nil) {
            return .problem
        }
        guard let state = monitor.state, let ct = monitor.ctReport else { return .neutral }
        switch HomeSupply(ctTotal: ct.totalPower, gridIn: state.gridInputPower,
                          batteryDischarge: state.packInputPower) {
        case .surplus: return .surplus
        case .battery: return .battery
        case .grid: return .drawingFromGrid
        }
    }

    private var sunSymbol: String {
        guard let state = monitor.state else { return "sun.max.fill" }
        return state.solarInputPower > 0 ? "sun.max.fill" : "sun.min.fill"
    }

    private var labelText: String {
        if monitor.offlineAlert { return String(localized: "hors ligne") }
        guard let state = monitor.state else { return "— W" }
        return segments(state).joined(separator: "  ")
    }

    /// Soleil teinté avec, en bas à droite, une pastille dont la forme dit
    /// l'état (la couleur seule ne suffit pas). nil pour l'état neutre : le
    /// soleil reste alors un symbole template que la barre recolore.
    static func glyph(symbol: String, state: GlyphState) -> NSImage? {
        let color: NSColor
        let badgeName: String
        switch state {
        case .neutral: return nil
        case .surplus: color = .systemGreen; badgeName = "leaf.fill"
        case .battery: color = .systemBlue; badgeName = "battery.50percent"
        case .drawingFromGrid: color = .systemOrange; badgeName = "bolt.fill"
        case .problem: color = .systemRed; badgeName = "exclamationmark"
        }
        let sunConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let badgeConfig = NSImage.SymbolConfiguration(pointSize: 8, weight: .heavy)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let sun = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(sunConfig),
              let badge = NSImage(systemSymbolName: badgeName, accessibilityDescription: nil)?
                .withSymbolConfiguration(badgeConfig) else { return nil }
        let size = NSSize(width: sun.size.width + badge.size.width * 0.55,
                          height: max(sun.size.height, 16))
        // Rendu immédiat dans un bitmap @2x : la barre de menu n'affiche pas
        // une image à dessin différé (NSImage(size:flipped:drawingHandler:))
        // insérée dans un Text — l'emplacement restait vide.
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        sun.draw(in: NSRect(x: 0, y: (size.height - sun.size.height) / 2,
                            width: sun.size.width, height: sun.size.height))
        badge.draw(in: NSRect(x: size.width - badge.size.width, y: 0,
                              width: badge.size.width, height: badge.size.height))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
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
            switch HomeSupply(ctTotal: ct.totalPower, gridIn: state.gridInputPower,
                              batteryDischarge: state.packInputPower) {
            case .surplus: parts.append(String(localized: "la production couvre la maison"))
            case .battery: parts.append(String(localized: "la maison vit sur sa batterie"))
            case .grid: parts.append(String(localized: "la maison tire du réseau"))
            }
        }
        return String(localized: "Zendure Monitor : \(parts.joined(separator: ", "))")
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
