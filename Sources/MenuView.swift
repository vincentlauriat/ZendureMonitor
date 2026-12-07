import SwiftUI
import ZendureCore

/// Menu-bar panel: a glance styled like a system menu (~300 pt, plain rows,
/// no cards) — live values, an optional mini flow line, the warnings that
/// matter, then menu-like items. Rows follow the `PanelRows` defaults
/// (Settings → Menu Bar); everything else lives in the main window.
struct MenuView: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PanelRows.solarKey) private var showSolar = true
    @AppStorage(PanelRows.batteryKey) private var showBattery = true
    @AppStorage(PanelRows.homeKey) private var showHome = true
    @AppStorage(PanelRows.gridKey) private var showGrid = true
    @AppStorage(PanelRows.flowKey) private var showFlow = true

    var body: some View {
        let status = ConnectionStatus(monitor: monitor)
        VStack(alignment: .leading, spacing: 0) {
            header(status)
            PanelSeparator()
            if let state = monitor.state {
                Group {
                    if showSolar { solarRow(state) }
                    if showBattery { batteryRow(state) }
                    if showHome { homeRow(state) }
                    if showGrid, let ct = monitor.ctReport { gridRow(ct) }
                    if showFlow { flowLine(state) }
                }
                .opacity(status.isStale ? 0.55 : 1)
            } else {
                PanelNote(text: monitor.lastError ?? String(localized: "Connexion au SolarFlow en cours…"),
                          systemImage: monitor.lastError == nil ? "hourglass" : "exclamationmark.triangle")
            }
            warnings(status)
            PanelSeparator()
            PanelMenuItem(title: "Ouvrir Zendure Monitor", shortcut: "⌘0") {
                dismiss()
                MainNavigation.shared.openMainWindow()
            }
            PanelMenuItem(title: "Réglages…", shortcut: "⌘,") {
                dismiss()
                openSettings()
                NSApp.activate()
            }
            PanelMenuItem(title: "Rechercher des mises à jour…") {
                dismiss()
                Updater.checkForUpdates()
            }
            PanelSeparator()
            PanelMenuItem(title: "Quitter Zendure Monitor", shortcut: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 5)
        .frame(width: 300)
    }

    // MARK: - En-tête

    private func header(_ status: ConnectionStatus) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: "Zendure Monitor")
                .font(.headline)
            Spacer()
            Image(systemName: status.systemImage)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text(verbatim: status.modeDescription))
            if let updatedAt = status.lastUpdate {
                Text(updatedAt, format: .dateTime.hour().minute().second())
                    .monospacedDigit()
                    .foregroundStyle(status.isStale ? Color.orange : Color.secondary)
                    .accessibilityLabel(Text("Mis à jour à \(updatedAt.formatted(date: .omitted, time: .standard))"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
    }

    // MARK: - Valeurs

    private func solarRow(_ state: DeviceState) -> some View {
        PanelValueRow(title: "Solaire", systemImage: "sun.max.fill", tint: EnergyPalette.solar,
                      value: Format.watts(state.solarInputPower))
    }

    private func batteryRow(_ state: DeviceState) -> some View {
        var parts: [String] = []
        if let soc = state.electricLevel { parts.append("\(Int(soc)) %") }
        if state.batteryFlow > 5 {
            parts.append("↑ \(Format.watts(state.batteryFlow))")
        } else if state.batteryFlow < -5 {
            parts.append("↓ \(Format.watts(-state.batteryFlow))")
        }
        let spoken = state.batteryFlow > 5
            ? String(localized: "Charge \(Format.watts(state.batteryFlow))")
            : state.batteryFlow < -5 ? String(localized: "Décharge \(Format.watts(-state.batteryFlow))")
                                     : String(localized: "Au repos")
        return PanelValueRow(title: "Batterie", systemImage: "battery.75percent", tint: EnergyPalette.battery,
                             value: parts.isEmpty ? "—" : parts.joined(separator: " · "),
                             spokenValue: ([state.electricLevel.map { "\(Int($0)) %" }, spoken].compactMap { $0 })
                                .joined(separator: ", "))
    }

    private func homeRow(_ state: DeviceState) -> some View {
        let total = monitor.ctReport.map {
            EnergyMath.homeTotal(ctTotal: $0.totalPower, gridIn: state.gridInputPower,
                                 outputHome: state.outputHomePower)
        } ?? state.outputHomePower
        return PanelValueRow(title: "Maison", systemImage: "house.fill", tint: EnergyPalette.home,
                             value: Format.watts(total))
    }

    private func gridRow(_ ct: CTReport) -> some View {
        let importing = ct.totalPower >= 0
        let watts = Format.watts(abs(ct.totalPower))
        return PanelValueRow(title: "Réseau", systemImage: "bolt.horizontal.fill", tint: EnergyPalette.grid,
                             value: (importing ? "↓ " : "↑ ") + watts,
                             spokenValue: "\(importing ? String(localized: "Soutirage") : String(localized: "Injection")) \(watts)")
    }

    /// Mini flow line: where the solar goes now and what feeds the home.
    @ViewBuilder
    private func flowLine(_ state: DeviceState) -> some View {
        let charge = max(0, state.batteryFlow)
        let toBattery = EnergyMath.solarToBattery(solar: state.solarInputPower, charge: charge,
                                                  gridIn: state.gridInputPower)
        // Pendant une injection, seule la part restée à la maison compte.
        let outputToHome = monitor.ctReport.map {
            EnergyMath.outputToHome(ctTotal: $0.totalPower, gridIn: state.gridInputPower,
                                    outputHome: state.outputHomePower)
        } ?? state.outputHomePower
        let solarToHome = max(0, min(outputToHome, state.solarInputPower - toBattery))
        let batteryToHome = state.batteryFlow < -5 ? -state.batteryFlow : 0
        let gridToHome = monitor.ctReport.map {
            EnergyMath.gridToHome(ctTotal: $0.totalPower, gridIn: state.gridInputPower)
        } ?? 0
        let segments: [(from: String, to: String, watts: Double, spoken: String)] = [
            ("sun.max.fill", "house.fill", solarToHome, String(localized: "solaire vers maison")),
            ("sun.max.fill", "battery.75percent", toBattery, String(localized: "solaire vers batterie")),
            ("battery.75percent", "house.fill", batteryToHome, String(localized: "batterie vers maison")),
            ("bolt.horizontal.fill", "house.fill", gridToHome, String(localized: "réseau vers maison")),
        ].filter { $0.watts > 5 }
        if !segments.isEmpty {
            HStack(spacing: 10) {
                ForEach(segments, id: \.spoken) { segment in
                    Text("\(Image(systemName: segment.from))\u{2009}→\u{2009}\(Image(systemName: segment.to)) \(Format.wattsCompact(segment.watts))")
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Flux d'énergie"))
            .accessibilityValue(Text(verbatim: segments.map { "\($0.spoken) \(Format.watts($0.watts))" }
                .joined(separator: ", ")))
        }
    }

    // MARK: - Avertissements

    @ViewBuilder
    private func warnings(_ status: ConnectionStatus) -> some View {
        if monitor.offlineAlert || status.isStale {
            PanelNote(text: String(localized: "Installation hors ligne"),
                      systemImage: "exclamationmark.triangle.fill", tint: .orange)
        }
        if let partial = monitor.partialMessage {
            PanelNote(text: partial, systemImage: "exclamationmark.triangle", tint: .orange)
        }
        if monitor.state != nil, let error = monitor.lastError {
            PanelNote(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
        }
        if monitor.localNetworkDenied {
            PanelNote(text: String(localized: "Accès au réseau local bloqué ?"),
                      systemImage: "wifi.exclamationmark", tint: .orange,
                      actionTitle: "Réessayer") { monitor.restart() }
        }
        if monitor.notificationsDenied {
            PanelNote(text: String(localized: "Notifications refusées"),
                      systemImage: "bell.slash", tint: .orange,
                      actionTitle: "Autoriser…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}

// MARK: - Éléments du panneau

/// Value row: tinted glyph, label, value right-aligned (like a menu item's
/// key equivalent column).
private struct PanelValueRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
    let value: String
    var spokenValue: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: spokenValue ?? value))
    }
}

/// Compact status line, optionally with a small action.
private struct PanelNote: View {
    let text: String
    let systemImage: String
    var tint: Color = .secondary
    var actionTitle: LocalizedStringKey? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }
}

/// Menu-like item: full-width, accent highlight on hover, shortcut hint on
/// the right.
private struct PanelMenuItem: View {
    let title: LocalizedStringKey
    var shortcut: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let shortcut {
                    Text(verbatim: shortcut)
                        .foregroundStyle(hovering ? Color.white.opacity(0.8) : Color.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .foregroundStyle(hovering ? Color.white : Color.primary)
            .background(hovering ? Color.accentColor : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct PanelSeparator: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
    }
}
