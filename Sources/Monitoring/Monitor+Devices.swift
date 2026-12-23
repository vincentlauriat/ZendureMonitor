import Foundation
import ZendureCore

/// API locale des SolarFlow : lecture, hôte de secours, bascule retour et commandes.
extension Monitor {
    /// TN3179 : un refus TCC « réseau local » remonte en ENETDOWN (POSIX 50)
    /// ou NSURLErrorNotConnectedToInternet. EHOSTUNREACH (65), -1004 et -1003
    /// sont ambigus (device éteint, mDNS bloqué…) mais méritent le même
    /// guidage — le bandeau reste formulé au conditionnel.
    static func looksLikeLocalNetworkDenial(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let nsError = current {
            if nsError.domain == NSPOSIXErrorDomain, nsError.code == 50 || nsError.code == 65 {
                return true
            }
            if nsError.domain == NSURLErrorDomain,
               [NSURLErrorNotConnectedToInternet,
                NSURLErrorCannotConnectToHost,
                NSURLErrorCannotFindHost].contains(nsError.code) {
                return true
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// One-shot probe used by the settings window ("Tester la connexion").
    func test(host: String) async -> Result<DeviceState, Error> {
        do { return .success(try await fetchReport(host: host)) }
        catch { return .failure(error) }
    }

    // MARK: - Fetching

    /// Bascule auto retour : en mode Cloud avec l'option active, sonde les
    /// hôtes locaux toutes les 60 s (timeout 5 s, hors du réseau domestique la
    /// sonde échoue vite) et repasse en local dès qu'un SolarFlow répond.
    func autoSwitchBackIfLocalReachable() async {
        guard autoSwitchMode, connectionMode == .cloud else { return }
        let targets = configuredHosts
        guard !targets.isEmpty,
              now().timeIntervalSince(lastLocalProbe) >= 60 else { return }
        lastLocalProbe = now()
        let reachable = await withTaskGroup(of: Bool.self) { group in
            for target in targets {
                group.addTask { [weak self] in (try? await self?.fetchReport(host: target)) != nil }
            }
            for await ok in group where ok { group.cancelAll(); return true }
            return false
        }
        if reachable {
            localFailureStreak = 0
            autoSwitchedToCloud = false
            connectionMode = .local
        }
    }

    /// Interroge tous les SolarFlow en parallèle — en séquentiel, un appareil
    /// éteint ajouterait son timeout (5 s) à chaque poll. Ne jette que s'il
    /// n'y a aucun hôte ; chaque échec reste porté par sa lecture.
    func localReadings() async throws -> [DeviceReading] {
        let hosts = configuredHosts
        guard !hosts.isEmpty else { throw ZendureError.noHost }
        let results = await withTaskGroup(of: (Int, DeviceReading).self) { group in
            for (index, host) in hosts.enumerated() {
                group.addTask { [weak self] in
                    var reading = DeviceReading(id: host, name: host)
                    guard let self else { return (index, reading) }
                    do {
                        // L'hôte de secours (VPN, relais) est rattaché au
                        // premier appareil, celui de l'installation d'origine.
                        let (state, answered) = index == 0
                            ? try await self.fetchWithFallback(primary: host)
                            : (try await self.fetchReport(host: host), host)
                        reading.state = state
                        reading.host = answered
                        if let sn = state.serialNumber { reading.name = sn }
                    } catch {
                        reading.error = error
                    }
                    return (index, reading)
                }
            }
            var collected: [(Int, DeviceReading)] = []
            for await result in group { collected.append(result) }
            return collected
        }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Hôte principal avec repli sur `fallbackHost` ; renvoie l'hôte qui a
    /// effectivement répondu (cible des commandes).
    private func fetchWithFallback(primary host: String) async throws -> (DeviceState, answeredBy: String) {
        let fallback = fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines)
        // Une fois passé sur l'hôte de secours, rester dessus : réessayer le
        // principal à chaque poll coûterait son timeout (5 s) à chaque
        // rafraîchissement. On ne le reteste que toutes les 2 min.
        if usingFallback, !fallback.isEmpty,
           now().timeIntervalSince(lastPrimaryAttempt) < 120 {
            if let state = try? await fetchReport(host: fallback) {
                return (state, fallback)
            }
            // Le secours ne répond plus : retomber sur l'essai complet.
        }
        lastPrimaryAttempt = now()
        do {
            return (try await fetchReport(host: host), host)
        } catch {
            guard !fallback.isEmpty else { throw error }
            return (try await fetchReport(host: fallback), fallback)
        }
    }

    // MARK: - Control (POST /properties/write)

    /// Sends a control command to ONE device. ⚠️ This drives the real battery.
    /// La cible est une lecture d'appareil (SN + hôte qui a répondu), jamais
    /// l'agrégat : avec plusieurs SolarFlow, un SN envoyé au mauvais hôte
    /// piloterait une batterie à l'aveugle.
    /// Mode Cloud : lecture seule — `properties/write` via MQTT n'a jamais été
    /// validé en réel, on refuse plutôt que de piloter la batterie à l'aveugle.
    func writeProperties(_ properties: [String: Any], to deviceID: DeviceReading.ID) async throws {
        guard connectionMode == .local else { throw ZendureError.cloudReadOnly }
        guard let device = devices.first(where: { $0.id == deviceID }),
              let sn = device.state?.serialNumber, let host = device.host else { throw ZendureError.noHost }
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, let url = URL(string: "http://\(target)/properties/write") else {
            throw ZendureError.noHost
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["sn": sn, "properties": properties])
        let (_, response) = try await transport.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ZendureError.badResponse(http.statusCode)
        }
        await refresh()
    }

    private func fetchReport(host: String) async throws -> DeviceState {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: "http://\(trimmed)/properties/report") else {
            throw ZendureError.noHost
        }
        let (data, response) = try await transport.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ZendureError.badResponse(http.statusCode)
        }
        return try ZendureParser.parse(data, now: now())
    }
}
