import SwiftUI
import ZendureCore

/// Écran « Appareils » de la fenêtre principale : topologie de l'installation
/// (schéma statique, décision O6), une carte par SolarFlow, le Smart CT et la
/// connexion. Le pilotage de la batterie passe par « Ajuster les limites… »
/// (feuille, décision O8) — jamais depuis un widget ou une notification.
struct DevicesScreen: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.openSettings) private var openSettings
    @State private var showingLimits = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if monitor.devices.isEmpty && monitor.state == nil {
                    emptyState
                } else {
                    installationCard
                    ForEach(Array(monitor.devices.enumerated()), id: \.element.id) { index, device in
                        DeviceDetailCard(device: device, index: index, count: monitor.devices.count)
                    }
                }
                smartCTCard
                connectionCard
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showingLimits) {
            AdjustLimitsSheet()
                .environmentObject(monitor)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Appareils")
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if monitor.connectionMode == .cloud { CloudReadOnlyBadge(autoSwitched: monitor.autoSwitchedToCloud) }
            Spacer()
            Button {
                showingLimits = true
            } label: {
                Label("Ajuster les limites…", systemImage: "slider.horizontal.3")
            }
            .help(Text("Réserve, charge maximale, injection, mode AC et limites de puissance"))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "battery.100percent.bolt")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Aucun SolarFlow pour l'instant")
                .font(.headline)
            Text(monitor.lastError ?? String(localized: "Connexion au SolarFlow en cours…"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Ouvrir les Réglages") { openSettings() }
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }

    // MARK: - Installation

    private var installationCard: some View {
        MetricCard(title: "Installation", systemImage: "point.3.connected.trianglepath.dotted") {
            if let state = monitor.state {
                EnergyFlowView(state: state, ctTotalPower: monitor.ctReport?.totalPower)
                    .frame(height: 300)
            } else {
                Text(monitor.lastError ?? String(localized: "Connexion au SolarFlow en cours…"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    // MARK: - Smart CT

    private var smartCTCard: some View {
        MetricCard(title: "Smart CT", systemImage: "gauge.with.dots.needle.33percent") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Hôte") {
                    Text(monitor.ctConfigured ? monitor.ctSourceLabel : String(localized: "non configuré"))
                        .textSelection(.enabled)
                }
                LabeledContent("État") {
                    ctStatus
                }
                if let ct = monitor.ctReport, ct.phases.count == 3 {
                    LabeledContent("Phases") {
                        Text(verbatim: zip(["A", "B", "C"], ct.phases)
                            .map { "\($0) \(Format.watts($1))" }
                            .joined(separator: " · "))
                            .monospacedDigit()
                    }
                }
                SmartCTControls(showsHostField: false)
                Text("Compteur au tableau électrique : mesure le soutirage réseau réel de la maison. Interrogé en local uniquement (le cloud ne relaie pas ses mesures). L'hôte se règle dans Réglages → Installation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var ctStatus: some View {
        if let ct = monitor.ctReport {
            Label {
                Text("Joignable — soutirage \(Format.watts(ct.totalPower))")
            } icon: {
                Image(systemName: "checkmark.circle")
            }
            .foregroundStyle(.green)
        } else if monitor.ctConfigured {
            Label(monitor.ctSource == .homeAssistant
                  ? String(localized: "Injoignable via Home Assistant")
                  : String(localized: "Injoignable (réseau local uniquement)"),
                  systemImage: "wifi.slash")
                .foregroundStyle(.orange)
        } else {
            Label("Aucun compteur", systemImage: "minus.circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Connexion

    private var connectionCard: some View {
        MetricCard(title: "Connexion", systemImage: "network") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Mode") {
                    Label(monitor.connectionMode == .cloud ? String(localized: "Cloud Zendure") : String(localized: "API locale"),
                          systemImage: monitor.connectionMode == .cloud ? "cloud" : "house")
                }
                if monitor.connectionMode == .local {
                    LabeledContent("Hôtes") {
                        Text(monitor.configuredHosts.isEmpty
                             ? String(localized: "non configuré")
                             : monitor.configuredHosts.joined(separator: ", "))
                            .textSelection(.enabled)
                    }
                    LabeledContent("Hôte de secours") {
                        if monitor.usingFallback {
                            Label {
                                Text("en cours d'utilisation — \(monitor.fallbackHost)")
                            } icon: {
                                Image(systemName: "arrow.triangle.branch")
                            }
                            .foregroundStyle(.orange)
                        } else {
                            Text(monitor.fallbackHost.isEmpty ? String(localized: "non configuré") : monitor.fallbackHost)
                        }
                    }
                }
                if monitor.autoSwitchMode {
                    LabeledContent("Bascule automatique") {
                        Text(monitor.autoSwitchedToCloud
                             ? String(localized: "active — passé en Cloud")
                             : String(localized: "active"))
                    }
                }
                LabeledContent("Collecteur 24/7") {
                    collectorStatus
                }
            }
        }
    }

    @ViewBuilder
    private var collectorStatus: some View {
        let host = monitor.historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.isEmpty {
            Text("non configuré")
        } else if monitor.collectorUnauthorized {
            Label {
                Text("jeton refusé — \(host)")
            } icon: {
                Image(systemName: "lock.trianglebadge.exclamationmark")
            }
            .foregroundStyle(.orange)
        } else if monitor.historyFromServer {
            Label {
                Text("collecteur 24/7 — \(host)")
            } icon: {
                Image(systemName: "externaldrive.badge.checkmark")
            }
            .foregroundStyle(.green)
        } else {
            Label {
                Text("injoignable — \(host)")
            } icon: {
                Image(systemName: "externaldrive.badge.xmark")
            }
            .foregroundStyle(.orange)
        }
    }
}

/// Carte d'un SolarFlow : état, batterie et packs, solaire, sorties, réglages
/// en cours, température, Wi-Fi, numéro de série et connexion. L'état se lit
/// au glyphe et au texte, jamais à la seule couleur.
struct DeviceDetailCard: View {
    @EnvironmentObject var monitor: Monitor
    var device: DeviceReading
    var index: Int
    var count: Int

    var body: some View {
        MetricCard(title: "SolarFlow \(index + 1)", systemImage: "battery.100percent.bolt") {
            VStack(alignment: .leading, spacing: 8) {
                statusLine
                if let state = device.state {
                    Divider()
                    rows(state)
                } else {
                    Label(device.error?.localizedDescription ?? String(localized: "Sans réponse"),
                          systemImage: "wifi.exclamationmark")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            if device.state != nil {
                Label("En ligne", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("Hors ligne", systemImage: "wifi.slash")
                    .foregroundStyle(.red)
            }
            Text(verbatim: "·").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(monitor.connectionMode == .cloud ? String(localized: "Cloud") : String(localized: "Local"))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .font(.callout)
    }

    /// Nom (SN ou nom cloud) et hôte qui a répondu, quand ils diffèrent.
    private var caption: String {
        guard let host = device.host, host != device.name else { return device.name }
        return "\(device.name) · \(host)"
    }

    @ViewBuilder
    private func rows(_ state: DeviceState) -> some View {
        LabeledContent("Batterie") {
            Text(batteryText(state)).monospacedDigit()
        }
        ForEach(Array(state.packs.enumerated()), id: \.element.id) { index, pack in
            LabeledContent("Pack \(index + 1)") {
                Text(packSummary(pack)).monospacedDigit()
            }
        }
        if let voltage = state.batteryVoltage {
            LabeledContent("Tension") {
                Text(verbatim: String(format: "%.1f V", voltage)).monospacedDigit()
            }
        }
        LabeledContent("Solaire") {
            Text(Format.watts(state.solarInputPower)).monospacedDigit()
        }
        if state.solarChannels.count > 1 {
            LabeledContent("Entrées PV") {
                Text(state.solarChannels.enumerated()
                    .map { "PV\($0.offset + 1) \(Format.watts($0.element))" }
                    .joined(separator: " · "))
                    .monospacedDigit()
            }
        }
        LabeledContent("Vers la maison") {
            Text(Format.watts(state.outputHomePower)).monospacedDigit()
        }
        LabeledContent("Depuis le réseau") {
            Text(Format.watts(state.gridInputPower)).monospacedDigit()
        }
        if let mode = state.acMode {
            LabeledContent("Mode AC") {
                Text(mode == 1 ? String(localized: "Charge (depuis le secteur)")
                               : String(localized: "Décharge (vers la maison)"))
            }
        }
        if let input = state.inputLimit, let output = state.outputLimit {
            LabeledContent("Limites charge / sortie") {
                Text(verbatim: "\(Format.watts(input)) / \(Format.watts(output))").monospacedDigit()
            }
        }
        if let socMin = state.socMin, let socMax = state.socMax {
            LabeledContent("Plage de charge") {
                Text(verbatim: "\(Int(socMin)) % – \(Int(socMax)) %").monospacedDigit()
            }
        }
        if let allowed = state.feedInAllowed {
            LabeledContent("Injection du surplus") {
                Text(allowed ? String(localized: "autorisée") : String(localized: "interdite"))
            }
        }
        if let temp = state.deviceTemperature {
            LabeledContent("Température") {
                Label {
                    Text(verbatim: "\(Int(temp.rounded())) °C").monospacedDigit()
                } icon: {
                    Image(systemName: temp > 45 ? "thermometer.high" : "thermometer.medium")
                }
                .foregroundStyle(temp > 45 ? Color.red : Color.primary)
            }
        }
        if let rssi = state.rssi {
            LabeledContent("Signal Wi-Fi") {
                Label {
                    Text(verbatim: "\(Int(rssi)) dBm (\(wifiQuality(rssi)))").monospacedDigit()
                } icon: {
                    Image(systemName: "wifi", variableValue: wifiLevel(rssi))
                }
            }
        }
        if let sn = state.serialNumber {
            LabeledContent("Numéro de série") {
                Text(sn).textSelection(.enabled)
            }
        }
        LabeledContent("Connexion") {
            Text(connectionText)
        }
        LabeledContent("Mise à jour") {
            Text(state.updatedAt.formatted(date: .omitted, time: .standard)).monospacedDigit()
        }
    }

    private var connectionText: String {
        if monitor.connectionMode == .cloud { return String(localized: "Cloud Zendure") }
        guard let host = device.host else { return String(localized: "réseau local") }
        let fallback = monitor.fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines)
        return !fallback.isEmpty && host == fallback
            ? String(localized: "hôte de secours") + " — \(host)"
            : String(localized: "réseau local") + " — \(host)"
    }

    private func batteryText(_ state: DeviceState) -> String {
        var parts: [String] = []
        if let soc = state.electricLevel { parts.append("\(Int(soc.rounded())) %") }
        if state.batteryFlow > 5 { parts.append(String(localized: "▲ charge") + " " + Format.watts(state.batteryFlow)) }
        if state.batteryFlow < -5 { parts.append(String(localized: "▼ décharge") + " " + Format.watts(-state.batteryFlow)) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func packSummary(_ pack: PackInfo) -> String {
        var parts: [String] = []
        if let soc = pack.socLevel { parts.append("\(Int(soc)) %") }
        if let temp = pack.temperature { parts.append("\(Int(temp.rounded())) °C") }
        if let power = pack.power, abs(power) > 5 { parts.append(Format.watts(power)) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// Mêmes seuils que le tableau de bord : ≥ −60 bon, ≥ −75 moyen.
    private func wifiQuality(_ rssi: Double) -> String {
        if rssi >= -60 { return String(localized: "bon") }
        if rssi >= -75 { return String(localized: "moyen") }
        return String(localized: "faible")
    }

    private func wifiLevel(_ rssi: Double) -> Double {
        if rssi >= -60 { return 1 }
        if rssi >= -75 { return 0.6 }
        return 0.3
    }
}
