import SwiftUI
import ZendureCore

/// Where the data comes from, derived from `connectionMode` (so cloud mode
/// never reads « réseau local »), shared by the Now toolbar pill and the
/// menu-bar panel.
@MainActor
struct ConnectionStatus {
    let monitor: Monitor

    var isCloud: Bool { monitor.connectionMode == .cloud }

    /// Data older than 60 s while polls fail: shown dimmed, with its time.
    var isStale: Bool {
        guard let state = monitor.state, monitor.lastError != nil else { return false }
        return Date.now.timeIntervalSince(state.updatedAt) > 60
    }

    var isHealthy: Bool { monitor.state != nil && monitor.lastError == nil }

    var systemImage: String {
        if isCloud { return "icloud" }
        return monitor.usingFallback ? "network" : "house"
    }

    /// Short mode name for the pill: « Local », « Local (secours) », « Cloud ».
    var shortMode: String {
        if isCloud { return String(localized: "Cloud") }
        return monitor.usingFallback ? String(localized: "Local (secours)") : String(localized: "Local")
    }

    /// Full mode sentence (popover, panel).
    var modeDescription: String {
        if isCloud {
            return monitor.autoSwitchedToCloud
                ? String(localized: "Cloud Zendure — bascule auto")
                : String(localized: "Cloud Zendure")
        }
        return monitor.usingFallback
            ? String(localized: "Connexion : locale — hôte de secours")
            : String(localized: "Connexion : locale — hôte principal")
    }

    /// Host polled in local mode; nil in cloud mode (MQTT broker, no host to show).
    var host: String? {
        if isCloud { return nil }
        if monitor.usingFallback {
            let fallback = monitor.fallbackHost.trimmingCharacters(in: .whitespaces)
            return fallback.isEmpty ? nil : fallback
        }
        let hosts = monitor.configuredHosts
        return hosts.isEmpty ? nil : hosts.joined(separator: ", ")
    }

    var lastUpdate: Date? { monitor.state?.updatedAt }
}

/// Toolbar pill: mode, last update and a health dot; the popover adds the
/// host, the last error and Retry. Replaces the 2.x panel footer.
struct ConnectionStatusPill: View {
    @EnvironmentObject private var monitor: Monitor
    @State private var showsDetails = false

    var body: some View {
        let status = ConnectionStatus(monitor: monitor)
        Button {
            showsDetails.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: status.isHealthy ? "circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(status.isHealthy ? Color.green : Color.orange)
                Image(systemName: status.systemImage)
                Text(status.shortMode)
                if let date = status.lastUpdate {
                    Text(date, format: .dateTime.hour().minute().second())
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .help(Text("État de la connexion"))
        .accessibilityLabel(Text("État de la connexion"))
        .accessibilityValue(Text(verbatim: accessibilityValue(status)))
        .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
            details(status)
        }
    }

    private func accessibilityValue(_ status: ConnectionStatus) -> String {
        var parts = [status.modeDescription]
        if let date = status.lastUpdate {
            parts.append(String(localized: "Mis à jour à \(date.formatted(date: .omitted, time: .standard))"))
        }
        if let error = monitor.lastError { parts.append(error) }
        return parts.joined(separator: ", ")
    }

    private func details(_ status: ConnectionStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(status.modeDescription, systemImage: status.systemImage)
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                if let host = status.host {
                    GridRow {
                        Text("Hôte").foregroundStyle(.secondary)
                        Text(verbatim: host).textSelection(.enabled)
                    }
                }
                GridRow {
                    Text("Dernière mise à jour").foregroundStyle(.secondary)
                    if let date = status.lastUpdate {
                        Text(date, format: .dateTime.hour().minute().second())
                            .monospacedDigit()
                    } else {
                        Text(verbatim: "—")
                    }
                }
            }
            .font(.callout)
            if let error = monitor.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Réessayer") {
                    monitor.restart()
                    showsDetails = false
                }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// Pastille permanente « Cloud : lecture seule », affichée sur Maintenant et
/// Appareils quand la source est le Cloud. Le sens passe par le cadenas et le
/// texte, pas par la teinte seule ; le popover dit ce que le Cloud fait perdre.
struct CloudReadOnlyBadge: View {
    @EnvironmentObject private var monitor: Monitor
    @State private var showsDetails = false

    var body: some View {
        Button {
            showsDetails.toggle()
        } label: {
            Label("Cloud : lecture seule", systemImage: "lock.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(Text("Ce que le mode Cloud ne permet pas"))
        .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Cloud : lecture seule", systemImage: "lock.fill")
                    .font(.headline)
                // Avec la bascule automatique, l'app sonde le réseau local et y revient seule.
                if monitor.autoSwitchMode, !monitor.configuredHosts.isEmpty {
                    Text("Le cloud Zendure refuse les écritures : les limites de la batterie se consultent, mais ne se modifient pas. Le retour en local se fera automatiquement sur le réseau domestique.")
                } else {
                    Text("Le cloud Zendure refuse les écritures : les limites de la batterie se consultent, mais ne se modifient pas. Repassez en mode local pour les régler.")
                }
                // Via Home Assistant, le Smart CT peut rester lisible à distance.
                if monitor.ctReport == nil {
                    Text("Le Smart CT se lit uniquement sur le réseau local : hors de chez vous, les échanges avec le réseau (soutirage, injection) ne sont pas mesurés.")
                }
                Text("Certains appareils ne remontent ni la réserve ni le plafond de charge en mode Cloud.")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(width: 320)
        }
    }
}
