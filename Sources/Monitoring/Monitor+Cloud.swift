import Foundation
import ZendureCore

/// Session cloud Zendure (MQTT) et Cloud Key.
extension Monitor {
    // MARK: - Cloud

    /// Applique le mode de connexion : démarre la session cloud ou l'arrête
    /// (retour au mode local).
    func applyConnectionMode() {
        if connectionMode == .cloud {
            startCloudService()
        } else {
            cloudService?.stop()
            cloudService = nil
            cloudStates = [:]
            cloudPhase = .notConfigured
        }
    }

    /// Démarre (ou redémarre) la session cloud avec le jeton du trousseau.
    func startCloudService() {
        guard startLoops else { return }
        let service: CloudService
        if let existing = cloudService {
            service = existing
        } else {
            service = CloudService()
            // Les callbacks sont dispatchés sur le main thread par CloudService.
            service.onPhaseChanged = { [weak self] phase in
                MainActor.assumeIsolated { self?.cloudPhase = phase }
            }
            service.onDevicesChanged = { [weak self] devices in
                MainActor.assumeIsolated { self?.cloudDevices = devices }
            }
            service.onStateChanged = { [weak self] deviceKey, state in
                MainActor.assumeIsolated {
                    self?.cloudStates[deviceKey] = state
                }
            }
            cloudService = service
        }
        guard let token = credentials.read(account: KeychainHelper.cloudKeyAccount),
              !token.isEmpty else {
            cloudPhase = .notConfigured
            return
        }
        service.start(cloudKeyToken: token)
    }

    /// Lecture de chaque appareil du compte depuis le flux MQTT — jette si la
    /// session cloud est en erreur ou sans appareil, pour que la chaîne
    /// d'erreur existante (lastError, watchdog, isStale) s'applique à
    /// l'identique ; un appareil sans données ou périmé porte son erreur.
    func cloudReadings() throws -> [DeviceReading] {
        if case .failed(let message) = cloudPhase {
            throw ZendureError.cloudUnavailable(message)
        }
        if cloudPhase == .notConfigured {
            throw ZendureError.noCloudKey
        }
        guard !cloudDevices.isEmpty else { throw ZendureError.cloudWaiting }
        return cloudDevices.map { device in
            var reading = DeviceReading(id: device.deviceKey, name: device.displayName)
            if let latest = cloudStates[device.deviceKey], let date = latest.lastUpdate {
                if now().timeIntervalSince(date) < Self.cloudStaleAfter {
                    reading.state = latest.deviceState(fallbackSerial: device.snNumber)
                } else {
                    reading.error = ZendureError.cloudStale
                }
            } else {
                reading.error = ZendureError.cloudWaiting
            }
            return reading
        }
    }

    /// Enregistre (ou efface, si vide) le Cloud Key dans le trousseau et
    /// relance la session cloud si le mode Cloud est actif.
    func saveCloudKey(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.cloudKeyAccount)
            cloudService?.stop()
            cloudStates = [:]
            cloudPhase = .notConfigured
        } else {
            credentials.save(trimmed, account: KeychainHelper.cloudKeyAccount)
            if connectionMode == .cloud { startCloudService() }
        }
    }

    func loadCloudKey() -> String? {
        credentials.read(account: KeychainHelper.cloudKeyAccount)
    }

    /// Sonde one-shot des réglages : décode le jeton et appelle deviceList.
    func testCloudKey(_ token: String) async -> Result<[ZendureDevice], Error> {
        do {
            let key = try CloudKey.decode(token)
            let (devices, _) = try await ZendureAPI.fetchDeviceList(cloudKey: key)
            return .success(devices)
        } catch {
            return .failure(error)
        }
    }
}
