import SwiftUI
import ZendureCore

/// Appareils : chaque SolarFlow tel que le collecteur l'a relevé, et l'état
/// du collecteur lui-même.
struct DevicesScreen: View {
    @Environment(NowModel.self) private var model
    @State private var health: CollectorHealth?
    @State private var healthError: String?

    var body: some View {
        NavigationStack {
            List {
                if let devices = model.now?.devices, !devices.isEmpty {
                    ForEach(Array(devices.enumerated()), id: \.offset) { index, device in
                        Section("SolarFlow \(index + 1)") {
                            row("Batterie", device.soc.map { "\(Int($0.rounded())) %" } ?? "—")
                            row("Packs", "\(device.packs)")
                            row("Solaire", Format.watts(device.solar))
                            row("Vers la maison", Format.watts(device.outputHome))
                            row(batteryLabel(device), Format.watts(abs(device.packIn - device.packOut)))
                            if device.gridIn > 0 { row("Charge secteur", Format.watts(device.gridIn)) }
                        }
                    }
                } else {
                    Text("Aucune mesure pour l'instant.").foregroundStyle(.secondary)
                }
                Section("Smart CT") {
                    if let ct = model.now?.ct {
                        row(ct < 0 ? "Injection" : "Soutirage", Format.watts(abs(ct)))
                    } else {
                        Text("Non mesuré").foregroundStyle(.secondary)
                    }
                }
                Section("Collecteur 24/7") {
                    if model.isDemo {
                        Text("Installation fictive (démonstration)").foregroundStyle(.secondary)
                    } else if let healthError {
                        Label(healthError, systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
                    } else if model.client == nil {
                        Text("Collecteur non configuré").foregroundStyle(.secondary)
                    } else if let health {
                        row("Appareils relevés", "\(health.devices.count)")
                        row("Compteur", health.ct == nil ? String(localized: "aucun") : String(localized: "configuré"))
                        if let last = health.lastSample {
                            row("Dernier relevé", Date(timeIntervalSince1970: TimeInterval(last))
                                .formatted(date: .omitted, time: .standard))
                        }
                        if let error = health.lastError {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            .navigationTitle("Appareils")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: model.server) { await loadHealth() }
            .refreshable { await loadHealth() }
        }
    }

    private func batteryLabel(_ device: CollectorNow.Device) -> LocalizedStringKey {
        device.packIn > device.packOut ? "Décharge" : "Charge"
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit() }
    }

    private func loadHealth() async {
        let server = model.server
        healthError = nil
        health = nil
        guard let client = model.client else { return }
        do {
            let result = try await client.health()
            guard server == model.server, !Task.isCancelled else { return }
            health = result
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard server == model.server else { return }
            healthError = error.localizedDescription
        }
    }
}
