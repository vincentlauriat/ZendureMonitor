import Foundation
import ZendureCore

/// Échanges avec le collecteur 24/7 : historique, courbes, totaux et réglages.
extension Monitor {
    // MARK: - 24/7 collector

    /// Enregistre (ou efface, si vide) le jeton du collecteur dans le trousseau,
    /// puis relit l'historique : un collecteur protégé refusait peut-être l'ancien.
    func saveCollectorToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.collectorTokenAccount)
            collectorToken = nil
        } else {
            credentials.save(trimmed, account: KeychainHelper.collectorTokenAccount)
            collectorToken = trimmed
        }
        hasCollectorToken = collectorToken != nil
        lastServerFetch = .distantPast
        pushedSettings = nil
        settingsRetry = nil
        settingsEpoch += 1
        Task { await refreshHistoryFromServer() }
    }

    /// Un calage seul ne se renvoie pas plus souvent : il bouge un peu à chaque calcul.
    static let gainOnlyPushInterval: TimeInterval = 15 * 60
    /// Attente avant de renvoyer après un échec ; plus longue pour un
    /// collecteur trop ancien pour connaître `/settings` (404).
    static let settingsRetryDelay: TimeInterval = 10 * 60
    static let settingsUnsupportedDelay: TimeInterval = 3600

    /// Publie l'installation sur le collecteur pour l'app iPhone, si elle a
    /// changé depuis le dernier envoi. Sans collecteur, ne fait rien.
    /// Renvoie vrai quand un envoi a réussi.
    @discardableResult
    func pushInstallationSettings(_ settings: InstallationSettings) async -> Bool {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, let url = URL(string: "http://\(server)/settings") else { return false }
        guard !isPushingSettings else {
            queuedSettings = settings
            return false
        }
        let moment = now()
        if let pushed = pushedSettings {
            if pushed.settings.hasSameContent(as: settings) { return false }
            if pushed.settings.differsOnlyByGain(from: settings),
               moment.timeIntervalSince(pushed.at) < Self.gainOnlyPushInterval { return false }
        }
        // Le calage bouge à chaque calcul : il ne relance pas un envoi en échec.
        if let retry = settingsRetry, moment < retry.after,
           retry.settings.hasSameContent(as: settings) || retry.settings.differsOnlyByGain(from: settings) {
            return false
        }
        guard let body = try? settings.encoded(), body.count <= InstallationSettings.maxBytes else {
            settingsRetry = (settings, moment.addingTimeInterval(Self.settingsUnsupportedDelay))
            return false
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let epoch = settingsEpoch
        isPushingSettings = true
        let status: Int?
        do {
            status = (try await collectorData(for: request).1 as? HTTPURLResponse)?.statusCode
        } catch {
            status = nil
        }
        isPushingSettings = false
        var sent = false
        // Collecteur ou jeton changé pendant l'envoi : ce résultat ne le concerne plus.
        if epoch == settingsEpoch {
            if status == 200 {
                pushedSettings = (settings, moment)
                settingsRetry = nil
                sent = true
            } else {
                let delay = status == 404 || status == 405 || status == 501
                    ? Self.settingsUnsupportedDelay : Self.settingsRetryDelay
                settingsRetry = (settings, moment.addingTimeInterval(delay))
            }
        }
        if let queued = queuedSettings {
            queuedSettings = nil
            if await pushInstallationSettings(queued) { sent = true }
        }
        return sent
    }

    /// Requête vers le collecteur. Avec un jeton, il part en `Bearer` et une
    /// redirection n'est jamais suivie, pour qu'il ne parte pas vers un autre hôte.
    private func collectorData(from url: URL) async throws -> (Data, URLResponse) {
        try await collectorData(for: URLRequest(url: url))
    }

    private func collectorData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let result: (Data, URLResponse)
        if let token = collectorToken {
            var request = request
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            result = try await transport.dataWithoutRedirects(for: request)
        } else if request.httpMethod == nil || request.httpMethod == "GET" {
            result = try await transport.data(from: request.url!)
        } else {
            // Un corps n'est jamais rejoué vers l'hôte d'une redirection.
            result = try await transport.dataWithoutRedirects(for: request)
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode
        collectorUnauthorized = status == 401
        if status == 401 { throw ZendureError.badResponse(401) }
        return result
    }

    /// Refreshes daily history + today's energy from the optional collector,
    /// at most once a minute. Silently falls back to local data when absent.
    func refreshHistoryFromServer() async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else {
            historyFromServer = false
            return
        }
        guard now().timeIntervalSince(lastServerFetch) >= 60 else { return }
        lastServerFetch = now()

        struct ServerDay: Decodable { let day: String; let wh: Double }
        struct ServerToday: Decodable { let day: String; let wh: Double }

        do {
            guard let dailyURL = URL(string: "http://\(server)/daily?days=90"),
                  let todayURL = URL(string: "http://\(server)/today") else { return }
            let (dailyData, _) = try await collectorData(from: dailyURL)
            let (todayData, _) = try await collectorData(from: todayURL)
            let days = try JSONDecoder().decode([ServerDay].self, from: dailyData)
            let today = try JSONDecoder().decode(ServerToday.self, from: todayData)

            var merged = days.compactMap { entry -> DayEnergy? in
                guard let date = DayKey.date(from: entry.day) else { return nil }
                return DayEnergy(day: entry.day, date: date, wh: entry.wh)
            }
            // Le collecteur peut avoir démarré après l'app : garder le meilleur
            // des deux mondes pour les jours où l'app a compté davantage.
            for local in collectDailyEnergy() {
                if let index = merged.firstIndex(where: { $0.day == local.day }) {
                    if local.wh > merged[index].wh {
                        merged[index] = local
                    }
                } else {
                    merged.append(local)
                }
            }
            dailyEnergy = Array(merged.sorted { $0.date < $1.date }.suffix(14))
            accumulator.mergeSolarWh(today.wh)
            energyTodayWh = accumulator.solarWh
            historyFromServer = true
            await loadServerCurves(day: todayCurves.day, force: true)
        } catch {
            historyFromServer = false
        }
    }

    /// Charge les courbes d'un jour depuis le collecteur (s'il est configuré).
    /// Un jour passé ne change plus : il n'est téléchargé qu'une fois après sa fin ;
    /// aujourd'hui est rechargé à chaque rafraîchissement (`force`). Un
    /// collecteur ancien, sans `/curves`, est simplement ignoré.
    func loadServerCurves(day: String, force: Bool = false) async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else { return }
        let isOver = day < DayKey.string(from: now())
        if !force, serverCurves[day] != nil, !(isOver && unfinishedServerCurves.contains(day)) { return }
        guard let curvesURL = URL(string: "http://\(server)/curves?day=\(day)"),
              let daysURL = URL(string: "http://\(server)/days") else { return }
        if let (data, response) = try? await collectorData(from: curvesURL),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let curves = try? JSONDecoder().decode(DayCurves.self, from: data),
           curves.day == day, curves.isValid, isCurrentServer(server) {
            serverCurves[day] = curves
            if isOver { unfinishedServerCurves.remove(day) } else { unfinishedServerCurves.insert(day) }
        }
        if let (data, _) = try? await collectorData(from: daysURL),
           let days = try? JSONDecoder().decode([String].self, from: data), isCurrentServer(server) {
            serverCurveDays = days
        }
    }

    /// Faux quand l'adresse du collecteur a changé pendant une requête : sa
    /// réponse vient de l'ancien et ne doit pas être gardée.
    private func isCurrentServer(_ server: String) -> Bool {
        historyServer.trimmingCharacters(in: .whitespacesAndNewlines) == server
    }

    /// Charge les totaux du collecteur pour `days`. Les jours passés ne
    /// changent plus : seuls sont demandés ceux qui manquent, ceux reçus avant leur
    /// fin et aujourd'hui.
    /// Un collecteur ancien, sans `/totals`, est ignoré (données du Mac seules).
    func loadServerTotals(for days: [String]) async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, let first = days.first, let last = days.last else { return }
        // La date réelle : au réveil du Mac, `todayCurves` est encore à la veille.
        let today = DayKey.string(from: now())
        guard first <= today else { return }
        let end = min(last, today)
        let missing = days.filter { $0 <= end && ($0 == today || serverTotals[$0] == nil || unfinishedServerTotals.contains($0)) }
        guard !missing.isEmpty,
              let url = URL(string: "http://\(server)/totals?from=\(missing.first!)&to=\(missing.last!)"),
              let (data, response) = try? await collectorData(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let rows = try? JSONDecoder().decode([DayTotals].self, from: data),
              isCurrentServer(server) else { return }
        for row in rows where days.contains(row.day) {
            serverTotals[row.day] = row
            if row.day < today { unfinishedServerTotals.remove(row.day) } else { unfinishedServerTotals.insert(row.day) }
        }
    }
}
