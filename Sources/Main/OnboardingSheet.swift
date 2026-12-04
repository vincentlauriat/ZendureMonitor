import SwiftUI
import ZendureCore

/// Première ouverture, tant qu'aucun appareil n'est configuré (voir
/// `Onboarding.shouldShow`) : trois étapes, chacune facultative — trouver le
/// SolarFlow (local ou Cloud), la position, puis Smart CT et collecteur 24/7.
/// Rien de neuf côté logique : mêmes réglages et mêmes composants que
/// Réglages → Connexion / Installation. Fermer la feuille, par n'importe quel
/// bouton, la désactive pour de bon (`Onboarding.dismissedKey`).
struct OnboardingSheet: View {
    @EnvironmentObject private var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Onboarding.dismissedKey) private var dismissed = false
    @State private var step: Int

    private static let stepCount = 3

    /// `startingStep` : étape affichée à l'ouverture (0 à 2) ; sert aux rendus de test.
    init(startingStep: Int = 0) {
        _step = State(initialValue: min(max(startingStep, 0), Self.stepCount - 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Group {
                switch step {
                case 0: FindDeviceStep()
                case 1: LocationStep(openSettings: openInstallationSettings)
                default: OptionalStep()
                }
            }
            .animation(reduceMotion ? nil : .default, value: step)
            footer
        }
        .padding(20)
        .frame(width: 520, height: 520)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Bienvenue dans Zendure Monitor")
                .font(.title2.bold())
            Text("Étape \(step + 1) sur \(Self.stepCount) — chaque étape est facultative, tout se règle aussi plus tard dans les Réglages.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack {
            Button("Tout passer") { finish() }
            Spacer()
            if step > 0 {
                Button("Précédent") { step -= 1 }
            }
            if step < Self.stepCount - 1 {
                Button("Passer cette étape") { step += 1 }
                Button("Suivant") { step += 1 }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Terminer") { finish() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func finish() {
        dismissed = true
        dismiss()
    }

    private func openInstallationSettings() {
        UserDefaults.standard.set(SettingsPane.installation.rawValue, forKey: "settingsPane")
        openSettings()
    }
}

// MARK: - Étape 1 : trouver le SolarFlow

private struct FindDeviceStep: View {
    @EnvironmentObject private var monitor: Monitor
    @StateObject private var discovery = DeviceDiscovery()
    @State private var testing = false
    @State private var testResult: (ok: Bool, text: String)?

    var body: some View {
        Form {
            Section("Trouver le SolarFlow") {
                Picker("Source", selection: $monitor.connectionMode) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if monitor.connectionMode == .cloud {
                CloudSettingsSection()
            } else {
                localSection
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var localSection: some View {
        Section("Appareil SolarFlow") {
            TextField("Adresse IP ou nom d'hôte", text: hostBinding,
                      prompt: Text("192.168.1.xx ou Zendure-….local"))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            HStack {
                Button(discovery.isSearching ? "Recherche…" : "Rechercher sur le réseau") {
                    discovery.start()
                }
                .disabled(discovery.isSearching)
                Button(testing ? "Test…" : "Tester") { runTest() }
                    .disabled(testing || monitor.configuredHosts.isEmpty)
            }

            // Le Smart CT s'annonce aussi en Bonjour : il a sa propre étape.
            ForEach(discovery.devices.filter { !$0.name.lowercased().contains("smartmeter") }) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.name).font(.callout)
                        Text(device.host).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if monitor.deviceHosts.first == device.host {
                        Text("Utilisé").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Utiliser") { hostBinding.wrappedValue = device.host }
                    }
                }
            }
            if discovery.hasSearched, !discovery.isSearching, discovery.devices.isEmpty {
                Label {
                    Text("Aucun appareil trouvé. Vérifiez que le SolarFlow est sur le même réseau, et que son API locale est active (app Zendure : ajouter un HEMS puis le quitter).")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "magnifyingglass")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let testResult {
                Label(testResult.text, systemImage: testResult.ok ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(testResult.ok ? .green : .red)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Premier appareil de l'installation (les suivants se règlent dans
    /// Réglages → Connexion).
    private var hostBinding: Binding<String> {
        Binding(
            get: { monitor.deviceHosts.first ?? "" },
            set: { value in
                if monitor.deviceHosts.isEmpty {
                    monitor.deviceHosts = [value]
                } else {
                    monitor.deviceHosts[0] = value
                }
                testResult = nil
            }
        )
    }

    private func runTest() {
        testing = true
        testResult = nil
        let hosts = monitor.configuredHosts
        Task {
            if let host = hosts.first {
                switch await monitor.test(host: host) {
                case .success(let state):
                    testResult = (true, String(localized: "Connecté") + " — "
                                  + Format.watts(state.solarInputPower) + " " + String(localized: "solaire"))
                case .failure(let error):
                    testResult = (false, error.localizedDescription)
                }
            }
            testing = false
        }
    }
}

// MARK: - Étape 2 : position

private struct LocationStep: View {
    var openSettings: () -> Void
    @AppStorage("sunLatitude") private var sunLatitude: Double = 0
    @AppStorage("sunLongitude") private var sunLongitude: Double = 0

    var body: some View {
        Form {
            Section("Position") {
                UseMacLocationButton()
                if sunLatitude != 0 || sunLongitude != 0 {
                    LabeledContent("Latitude", value: sunLatitude.formatted(.number.precision(.fractionLength(0...4))))
                    LabeledContent("Longitude", value: sunLongitude.formatted(.number.precision(.fractionLength(0...4))))
                }
                Text("Sert aux éphémérides de la section Soleil (lever, coucher, élévation) et à la prévision de production. Jamais transmise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button("Saisir les coordonnées et les panneaux dans les Réglages…") { openSettings() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Étape 3 : Smart CT et collecteur

private struct OptionalStep: View {
    @EnvironmentObject private var monitor: Monitor

    var body: some View {
        Form {
            Section("Compteur Smart CT (optionnel)") {
                SmartCTControls()
                Text("Compteur au tableau électrique : mesure le soutirage réseau réel de la maison, affiché dans le schéma de flux. Interrogé en local uniquement (le cloud ne relaie pas ses mesures).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Collecteur 24/7 (optionnel)") {
                TextField("Serveur d'historique", text: $monitor.historyServer, prompt: Text(verbatim: "raspberrypi.local:8897"))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Text("Collecteur optionnel sur une machine toujours allumée — un Raspberry Pi du réseau local, par exemple (voir Scripts/collector) : l'historique et les courbes du jour restent complets, même quand ce Mac est éteint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}
