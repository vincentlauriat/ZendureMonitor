import SwiftUI
import ZendureCore

/// Réglage du compteur Smart CT : hôte, détection Bonjour, test. Partagé par
/// Réglages → Installation et la carte Smart CT de l'écran Appareils. Le
/// compteur est interrogé en local quel que soit le mode : le cloud Zendure
/// ne relaie pas ses mesures.
struct SmartCTControls: View {
    @EnvironmentObject var monitor: Monitor
    /// Faux : l'hôte n'est pas modifiable ici (carte de l'écran Appareils).
    var showsHostField = true
    @StateObject private var discovery = DeviceDiscovery()
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false
    /// Saisie du jeton HA : jamais relu du trousseau vers l'écran.
    @State private var tokenDraft = ""

    var body: some View {
        if showsHostField {
            Picker("Source", selection: $monitor.ctSource) {
                Text("Compteur en direct").tag(SmartCTSource.direct)
                Text("Via Home Assistant").tag(SmartCTSource.homeAssistant)
            }
            .onChange(of: monitor.ctSource) { testResult = nil }
        }
        if monitor.ctSource == .homeAssistant {
            homeAssistantControls
        } else {
            directControls
        }
    }

    // MARK: - Home Assistant

    @ViewBuilder private var homeAssistantControls: some View {
        if showsHostField {
            TextField("URL de Home Assistant", text: $monitor.homeAssistantURL,
                      prompt: Text(verbatim: "http://homeassistant.local:8123"))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            TextField("Entité du Smart CT", text: $monitor.homeAssistantCTEntity,
                      prompt: Text(verbatim: HomeAssistantCT.defaultEntity))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            HStack {
                SecureField("Jeton Home Assistant", text: $tokenDraft,
                            prompt: Text(monitor.hasHomeAssistantToken ? "Enregistré (saisir pour changer)"
                                                  : "Jeton d'accès longue durée"))
                    .textFieldStyle(.roundedBorder)
                Button("Enregistrer") {
                    monitor.saveHomeAssistantToken(tokenDraft)
                    tokenDraft = ""
                }
                .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if monitor.hasHomeAssistantToken {
                    Button("Effacer", role: .destructive) {
                        monitor.saveHomeAssistantToken("")
                    }
                }
            }
            Text("Jeton à créer dans Home Assistant : Profil → Sécurité → Jetons d'accès longue durée. Il est rangé dans le trousseau du Mac. L'entité doit donner la puissance au compteur en W, positive quand la maison tire du réseau.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button(testing ? "Test…" : "Tester") { runHomeAssistantTest() }
            .disabled(testing || monitor.homeAssistantURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        testResultLabel
    }

    private func runHomeAssistantTest() {
        testing = true
        testResult = nil
        let url = monitor.homeAssistantURL
        let entity = monitor.homeAssistantCTEntity
        let token = tokenDraft
        Task {
            report(await monitor.testSmartCTViaHomeAssistant(url: url, entity: entity, token: token))
        }
    }

    // MARK: - Direct

    @ViewBuilder private var directControls: some View {
        if showsHostField {
            TextField("Hôte du Smart CT", text: $monitor.ctHost,
                      prompt: Text(verbatim: "Zendure-smartMeter3CT-….local"))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
        }

        HStack {
            Button(discovery.isSearching ? "Recherche…" : "Détecter sur le réseau") {
                discovery.start()
            }
            .disabled(discovery.isSearching)
            Button(testing ? "Test…" : "Tester") { runTest() }
                .disabled(testing || monitor.ctHost.isEmpty)
        }

        ForEach(discovery.devices.filter { $0.name.lowercased().contains("smartmeter") || $0.name.lowercased().contains("3ct") }) { device in
            HStack {
                VStack(alignment: .leading) {
                    Text(device.name).font(.callout)
                    Text(device.host).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if monitor.ctHost == device.host {
                    Text("Utilisé").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Utiliser") { monitor.ctHost = device.host }
                }
            }
        }

        testResultLabel
    }

    @ViewBuilder private var testResultLabel: some View {
        if let testResult {
            Label(testResult, systemImage: testOK ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(testOK ? .green : .red)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runTest() {
        testing = true
        testResult = nil
        let host = monitor.ctHost
        Task {
            report(await monitor.testSmartCT(host: host))
        }
    }

    private func report(_ result: Result<CTReport, Error>) {
        switch result {
        case .success(let report):
            testOK = true
            testResult = String(localized: "Connecté — soutirage réseau : ") + Format.watts(report.totalPower)
        case .failure(let error):
            testOK = false
            testResult = error.localizedDescription
        }
        testing = false
    }
}
