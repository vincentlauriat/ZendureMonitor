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
                if let batteries = model.live?.batteries, !batteries.isEmpty {
                    ForEach(Array(batteries.enumerated()), id: \.offset) { _, battery in
                        Section {
                            if let device = battery.device {
                                rows(device)
                                if let low = device.socMin { row("Réserve", "\(Int(low.rounded())) %") }
                                if let high = device.socMax { row("Plafond", "\(Int(high.rounded())) %") }
                                if let date = battery.updatedAt {
                                    if Date().timeIntervalSince(date) > 600 {
                                        // Comptée quand même si toutes les batteries sont en retard.
                                        let isLeftOut = Int(date.timeIntervalSince1970) < model.now?.ts ?? 0
                                        Label(isLeftOut ? "Ancienne mesure, non comptée dans les totaux" : "Ancienne mesure", systemImage: "clock.badge.exclamationmark")
                                            .font(.footnote)
                                    }
                                    row("Mesuré", Calendar.current.isDateInToday(date)
                                        ? date.formatted(date: .omitted, time: .standard)
                                        : date.formatted(date: .abbreviated, time: .shortened))
                                }
                            } else {
                                Text("État illisible pour l'instant.").foregroundStyle(.secondary)
                            }
                        } header: {
                            Text(verbatim: battery.model)
                        } footer: {
                            if !battery.isVerified {
                                Text("Modèle pas encore vérifié : compare les chiffres à ceux de l'app Zendure.")
                            }
                        }
                    }
                } else if let devices = model.now?.devices, !devices.isEmpty {
                    ForEach(Array(devices.enumerated()), id: \.offset) { index, device in
                        Section("SolarFlow \(index + 1)") {
                            rows(device)
                        }
                    }
                } else {
                    Text("Aucune mesure pour l'instant.").foregroundStyle(.secondary)
                }
                if model.measuresWholeHome { collectorSections }
            }
            .navigationTitle("Appareils")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: model.sourceID) { await loadHealth() }
            .refreshable { await loadHealth() }
        }
    }

    @ViewBuilder
    private var collectorSections: some View {
        Section("Smart CT") {
            if let ct = model.now?.ct {
                powerRow(ct < 0 ? "Injection" : "Soutirage", abs(ct))
            } else {
                Text("Non mesuré").foregroundStyle(.secondary)
            }
        }
        Section("Collecteur 24/7") {
            if model.isDemo {
                Text("Installation fictive (démonstration)").foregroundStyle(.secondary)
            } else if let healthError {
                Label {
                    Text(healthError)
                } icon: {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                }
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
                    Label {
                        Text(error)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    .font(.footnote)
                }
            } else {
                ProgressView().accessibilityLabel("Lecture de l'état du collecteur")
            }
        }
    }

    @ViewBuilder
    private func rows(_ device: CollectorNow.Device) -> some View {
        row("Batterie", device.soc.map { "\(Int($0.rounded())) %" } ?? "—", spoken: Spoken.level(device.soc))
        row("Packs", "\(device.packs)")
        powerRow("Solaire", device.solar)
        powerRow("Vers la maison", device.outputHome)
        powerRow(batteryLabel(device), abs(device.packIn - device.packOut))
        if device.gridIn > 0 { powerRow("Charge secteur", device.gridIn) }
    }

    private func batteryLabel(_ device: CollectorNow.Device) -> LocalizedStringKey {
        device.packIn > device.packOut ? "Décharge" : "Charge"
    }

    private func row(_ title: LocalizedStringKey, _ value: String, spoken: String? = nil) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(spoken ?? value)
    }

    private func powerRow(_ title: LocalizedStringKey, _ watts: Double) -> some View {
        row(title, Format.watts(watts), spoken: Spoken.power(watts))
    }

    private func loadHealth() async {
        let server = model.sourceID
        healthError = nil
        health = nil
        guard let client = model.client else { return }
        do {
            let result = try await client.health()
            guard server == model.sourceID, !Task.isCancelled else { return }
            health = result
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard server == model.sourceID else { return }
            healthError = error.localizedDescription
        }
    }
}
