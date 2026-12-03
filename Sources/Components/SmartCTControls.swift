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

    var body: some View {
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
            let result = await monitor.testSmartCT(host: host)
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
}
