import Foundation
import ZendureCore

/// Secrets du compte : le trousseau partagé dans l'app, la mémoire dans les tests.
struct SecretStore: Sendable {
    var read: @Sendable (String) -> Keychain.ReadResult
    var save: @Sendable (String, String) -> Bool
    var delete: @Sendable (String) -> Void

    static let keychain = SecretStore(read: { Keychain.read($0) }, save: { Keychain.save($0, $1) },
                                      delete: { Keychain.delete($0) })
}

/// Le compte Zendure comme source de mesures : état en direct, courbes et totaux
/// lus par l'API privée de l'app officielle (`ZendureAppAPI`). Lecture seule.
///
/// Un seul exemplaire par processus : la connexion et les courbes du jour, près
/// d'un mégaoctet par batterie, sont partagées entre les écrans.
actor ZendureAccount: MeasureSource {
    enum Failure: LocalizedError, Equatable {
        /// Identifiants refusés, ou absents : seul l'utilisateur peut y remédier.
        case signInRequired
        case credentialsUnavailable
        case noBattery
        /// Réponse que l'app ne sait pas lire.
        case unexpected
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .signInRequired: String(localized: "Reconnecte-toi à ton compte Zendure dans Réglages.")
            case .credentialsUnavailable: String(localized: "Trousseau verrouillé : déverrouille l'iPhone.")
            case .noBattery: String(localized: "Aucune batterie sur ce compte Zendure.")
            case .unexpected: String(localized: "Zendure ne répond plus comme prévu.")
            case .http(let code): String(localized: "Zendure a répondu \(code)")
            }
        }
    }

    struct Credentials: Codable, Equatable {
        var account: String
        var password: String
    }

    private struct StoredSession: Codable {
        var id: String
        var token: String
        var node: URL
    }

    static let credentialsKey = "zendureAccount"
    static let sessionKey = "zendureSession"
    /// Compte dont Zendure a refusé les identifiants : l'app et le widget cessent
    /// d'essayer jusqu'à une nouvelle saisie, pour ne pas bloquer le compte.
    static let refusedKey = "accountRefused"
    /// Modèles comparés à un relevé local.
    private static let verifiedModels = ["2400 pro"]

    static let urlSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    nonisolated let id: String
    nonisolated var liveInterval: TimeInterval { 15 }
    nonisolated var dayInterval: TimeInterval { 300 }
    nonisolated var maxLiveInterval: TimeInterval { 300 }
    nonisolated var measuresWholeHome: Bool { false }

    private let secrets: SecretStore
    // `UserDefaults` accepte les accès concurrents.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let urlSession: URLSession
    private let directory: URL?
    private let clock: @Sendable () -> Date

    private var closed = false
    private var session: ZendureAppAPI.Session?
    private var loginTask: Task<ZendureAppAPI.Session, Error>?
    private var devices: (list: [ZendureAppAPI.AppDevice], readAt: Date)?
    /// Packs de chaque batterie ; absent tant que l'appareil n'a pas été lu.
    private var packs: [String: Int] = [:]
    private var meters: Set<String> = []
    private var dayTasks: [String: Task<MeasuredDay?, Error>] = [:]
    private var days: [String: (day: MeasuredDay?, readAt: Date)] = [:]
    private var ranges: [String: (totals: MeasuredDays, readAt: Date)] = [:]

    /// `id` : identifiant opaque tiré à la connexion, jamais l'adresse e-mail.
    init(id: String, secrets: SecretStore = .keychain, defaults: UserDefaults = SharedStore.defaults,
         urlSession: URLSession = ZendureAccount.urlSession, directory: URL? = ZendureAccount.cacheDirectory,
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.id = id
        self.secrets = secrets
        self.defaults = defaults
        self.urlSession = urlSession
        self.directory = directory?.appending(path: id)
        self.clock = clock
    }

    static var cacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appending(path: "ZendureAccount")
    }

    // MARK: - Connexion

    /// Essaie ces identifiants une fois et, s'ils sont acceptés, les garde.
    func signIn(_ credentials: Credentials) async throws {
        let session = try await Self.login(credentials, urlSession: urlSession)
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        guard let data = try? JSONEncoder().encode(credentials),
              secrets.save(String(decoding: data, as: UTF8.self), Self.credentialsKey) else {
            throw Failure.credentialsUnavailable
        }
        defaults.removeObject(forKey: Self.refusedKey)
        keep(session)
    }

    /// Arrête tout et efface identifiants, jeton et mesures gardées. Rien n'est
    /// écrit ensuite, même par une requête en cours.
    func signOut() {
        retire()
        secrets.delete(Self.credentialsKey)
        secrets.delete(Self.sessionKey)
        defaults.removeObject(forKey: Self.refusedKey)
    }

    /// Remplacé par une nouvelle connexion : s'arrête et efface ses mesures.
    func retire() {
        closed = true
        loginTask?.cancel()
        dayTasks.values.forEach { $0.cancel() }
        session = nil
        days = [:]
        ranges = [:]
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func keep(_ session: ZendureAppAPI.Session) {
        // Le widget a pu être déconnecté par l'app pendant sa requête.
        guard !closed, secrets.read(Self.credentialsKey).value != nil else { return }
        self.session = session
        let stored = StoredSession(id: id, token: session.accessToken, node: session.serverNodeUrl)
        if let data = try? JSONEncoder().encode(stored) {
            _ = secrets.save(String(decoding: data, as: UTF8.self), Self.sessionKey)
        }
    }

    private func storedSession() -> ZendureAppAPI.Session? {
        guard let text = secrets.read(Self.sessionKey).value,
              let stored = try? JSONDecoder().decode(StoredSession.self, from: Data(text.utf8)),
              stored.id == id, ZendureAppAPI.isTrusted(stored.node) else { return nil }
        return ZendureAppAPI.Session(accessToken: stored.token, serverNodeUrl: stored.node)
    }

    /// Session valable ; `refused` est le jeton que Zendure vient de refuser. Les
    /// demandes simultanées partagent une seule connexion.
    private func currentSession(refused: String? = nil) async throws -> ZendureAppAPI.Session {
        guard !closed else { throw CancellationError() }
        guard defaults.string(forKey: Self.refusedKey) != id else { throw Failure.signInRequired }
        if let session, session.accessToken != refused { return session }
        // L'app ou le widget a pu se reconnecter entre-temps.
        if let stored = storedSession(), stored.accessToken != refused {
            session = stored
            return stored
        }
        if let loginTask { return try await loginTask.value }
        let credentials: Credentials
        switch secrets.read(Self.credentialsKey) {
        case .found(let text):
            guard let decoded = try? JSONDecoder().decode(Credentials.self, from: Data(text.utf8)) else {
                throw Failure.signInRequired
            }
            credentials = decoded
        case .absent: throw Failure.signInRequired
        case .unavailable: throw Failure.credentialsUnavailable
        }
        let task = Task { [urlSession] in try await Self.login(credentials, urlSession: urlSession) }
        loginTask = task
        defer { loginTask = nil }
        do {
            let fresh = try await task.value
            guard !closed else { throw CancellationError() }
            keep(fresh)
            return fresh
        } catch Failure.signInRequired {
            refuse()
            throw Failure.signInRequired
        }
    }

    private func refuse() {
        guard !closed else { return }
        session = nil
        defaults.set(id, forKey: Self.refusedKey)
    }

    /// Tout refus de Zendure vaut « identifiants à revoir » ; une panne, non.
    private static func login(_ credentials: Credentials, urlSession: URLSession) async throws -> ZendureAppAPI.Session {
        let request = ZendureAppAPI.loginRequest(base: ZendureAppAPI.defaultBase, account: credentials.account,
                                                 password: credentials.password)
        do {
            return try ZendureAppAPI.parseLogin(try await send(request, urlSession: urlSession))
        } catch let error as ZendureAppAPI.APIError {
            switch error {
            case .unauthorized, .refused: throw Failure.signInRequired
            default: throw Failure.unexpected
            }
        } catch Failure.http(let code) where [400, 403, 404, 422].contains(code) {
            throw Failure.signInRequired
        }
    }

    // MARK: - Requêtes

    private static func send(_ request: URLRequest, urlSession: URLSession) async throws -> Data {
        let (data, response) = try await urlSession.data(for: request, delegate: NoRedirect())
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401: throw ZendureAppAPI.APIError.unauthorized("HTTP 401")
        case let status: throw Failure.http(status)
        }
    }

    /// Envoie puis lit une réponse ; un jeton refusé vaut une seule reconnexion.
    private func call<T>(_ request: (ZendureAppAPI.Session) -> URLRequest,
                         _ parse: (Data) throws -> T) async throws -> T {
        let session = try await currentSession()
        do {
            return try parse(try await Self.send(request(session), urlSession: urlSession))
        } catch let error as ZendureAppAPI.APIError where error.isUnauthorized {
            let fresh = try await currentSession(refused: session.accessToken)
            do {
                return try parse(try await Self.send(request(fresh), urlSession: urlSession))
            } catch let error as ZendureAppAPI.APIError where error.isUnauthorized {
                // Un jeton tout neuf refusé : insister ne servirait à rien.
                refuse()
                throw Failure.signInRequired
            }
        }
    }

    /// Erreur montrée à l'utilisateur : jamais le texte du serveur.
    private static func shown(_ error: Error) -> Error {
        error is ZendureAppAPI.APIError ? Failure.unexpected : error
    }

    private func deviceList() async throws -> [ZendureAppAPI.AppDevice] {
        if let devices, clock().timeIntervalSince(devices.readAt) < 3600 { return devices.list }
        let list = try await call({ ZendureAppAPI.appDeviceListRequest(base: ZendureAppAPI.defaultBase, session: $0) },
                                  ZendureAppAPI.parseAppDevices)
        guard !closed else { throw CancellationError() }
        devices = (list, clock())
        return list
    }

    // MARK: - État en direct

    func now() async throws -> LiveReading {
        do { return try await readNow() } catch { throw Self.shown(error) }
    }

    private func readNow() async throws -> LiveReading {
        let candidates = try await deviceList().filter { !meters.contains($0.id) }
        // Une batterie illisible ne masque pas les autres.
        let results = await withTaskGroup(of: (Int, Result<ZendureAppAPI.LiveState?, Error>).self) { group in
            for (index, device) in candidates.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await self.call({ ZendureAppAPI.detailRequest(session: $0, device: device) },
                                                                    ZendureAppAPI.parseDetail)))
                    } catch { return (index, .failure(error)) }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        var states: [ZendureAppAPI.LiveState] = []
        var batteries: [BatteryInfo] = []
        var firstError: Error?
        for (index, device) in candidates.enumerated() {
            let model = device.model ?? device.displayName
            let verified = Self.verifiedModels.contains { model.lowercased().contains($0) }
            switch results[index] {
            case .success(let state):
                guard let state else {
                    // Ni pack ni niveau : un compteur.
                    meters.insert(device.id)
                    continue
                }
                packs[device.id] = state.device.packs
                states.append(state)
                batteries.append(BatteryInfo(model: model, isVerified: verified, device: state.device, updatedAt: state.updatedAt))
            case .failure(let error):
                if case Failure.signInRequired = error { throw error }
                firstError = firstError ?? error
                batteries.append(BatteryInfo(model: model, isVerified: verified))
            case nil: break
            }
        }
        guard let installation = ZendureAppAPI.combinedNow(states, now: clock()) else {
            throw firstError ?? Failure.noBattery
        }
        return LiveReading(now: installation.now, batteries: batteries,
                           silentDevices: installation.silentDevices + batteries.count - states.count)
    }

    /// Batteries du compte et leurs packs. Une batterie dont l'état ne se lit pas
    /// compte pour un pack : ses courbes, elles, peuvent être lisibles.
    private func batteries() async throws -> [(device: ZendureAppAPI.AppDevice, packs: Int)] {
        let list = try await deviceList()
        if !list.allSatisfy({ meters.contains($0.id) || packs[$0.id] != nil }) { _ = try await readNow() }
        let batteries = list.filter { !meters.contains($0.id) }.map { ($0, packs[$0.id] ?? 1) }
        guard !batteries.isEmpty else { throw Failure.noBattery }
        return batteries
    }

    // MARK: - Un jour

    func day(_ day: String) async throws -> MeasuredDay? {
        if let known = days[day], known.readAt >= Self.freshness(day, now: clock(), interval: dayInterval) { return known.day }
        if let kept: MeasuredDay = load("day-\(day)") {
            days[day] = (kept, clock())
            return kept
        }
        if let running = dayTasks[day] { return try await running.value }
        let task = Task { try await self.readDay(day) }
        dayTasks[day] = task
        defer { dayTasks[day] = nil }
        do { return try await task.value } catch { throw Self.shown(error) }
    }

    private func readDay(_ day: String) async throws -> MeasuredDay? {
        let readAt = clock()
        // Une batterie manquante fausserait la somme : l'échec d'une seule arrête tout.
        let read = try await withThrowingTaskGroup(of: (ZendureAppAPI.DeviceDay, Int).self) { group in
            for (device, packs) in try await batteries() {
                group.addTask {
                    async let energy = self.call({ ZendureAppAPI.energyRequest(session: $0, device: device, date: day, minutes: true) }, Self.checked)
                    async let level = self.call({ ZendureAppAPI.levelRequest(session: $0, device: device, date: day) }, Self.checked)
                    return (try ZendureAppAPI.parseDay(day, energy: try await energy, level: try await level), packs)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        let result = ZendureAppAPI.combinedDay(day, batteries: read).map {
            MeasuredDay(curves: $0.curves, totals: $0.totals, hidden: $0.hidden, silentDevices: $0.silentDevices)
        }
        days[day] = (result, readAt)
        if let result, Self.isFinal(day, readAt) { save(result, "day-\(day)") }
        return result
    }

    /// Réponse brute, une fois son enveloppe acceptée (jeton refusé compris).
    private static func checked(_ data: Data) throws -> Data {
        try ZendureAppAPI.checkEnvelope(data)
        return data
    }

    // MARK: - Totaux

    func totals(from: String, to: String) async throws -> MeasuredDays {
        do {
            var result = MeasuredDays()
            for chunk in Self.chunks(from: from, to: to) {
                result.formUnion(try await chunkTotals(from: chunk.from, to: chunk.to))
            }
            return result
        } catch { throw Self.shown(error) }
    }

    private func chunkTotals(from: String, to: String) async throws -> MeasuredDays {
        let key = "totals-\(from)-\(to)"
        if let known = ranges[key], known.readAt >= Self.freshness(to, now: clock(), interval: dayInterval) { return known.totals }
        if let kept: MeasuredDays = load(key) {
            ranges[key] = (kept, clock())
            return kept
        }
        let readAt = clock()
        let read = try await withThrowingTaskGroup(of: ZendureAppAPI.DailyTotals.self) { group in
            for (device, _) in try await batteries() {
                group.addTask {
                    async let energy = self.call({ ZendureAppAPI.dailyTotalsRequest(session: $0, device: device, from: from, to: to) }, Self.checked)
                    async let levels = self.call({ ZendureAppAPI.dailyLevelsRequest(session: $0, device: device, from: from, to: to) }, Self.checked)
                    return try ZendureAppAPI.parseDailyTotals(energy: try await energy, levels: try await levels, now: readAt)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        let combined = ZendureAppAPI.combinedTotals(read)
        let result = MeasuredDays(days: Dictionary(combined.days.map { ($0.day, $0) }, uniquingKeysWith: { $1 }),
                                  hidden: combined.hidden, incompleteDays: combined.incompleteDays)
        ranges[key] = (result, readAt)
        if Self.isFinal(to, readAt) { save(result, key) }
        return result
    }

    /// Plages d'un mois au plus, par mois du calendrier : la seule longueur
    /// vérifiée sur un vrai compte, et des mois passés qui se gardent.
    static func chunks(from: String, to: String) -> [(from: String, to: String)] {
        let calendar = PeriodCalendar.calendar
        guard let start = DayKey.date(from: from), let end = DayKey.date(from: to), start <= end else { return [] }
        if calendar.dateComponents([.day], from: start, to: end).day ?? 0 < 31 { return [(from, to)] }
        var result: [(String, String)] = []
        var first = start
        while first <= end {
            guard let month = calendar.dateInterval(of: .month, for: first),
                  let last = calendar.date(byAdding: .day, value: -1, to: month.end) else { break }
            result.append((DayKey.string(from: first), DayKey.string(from: min(last, end))))
            first = month.end
        }
        return result
    }

    /// Une lecture plus ancienne que cette date est à refaire : jamais pour un
    /// jour lu après sa fin.
    private static func freshness(_ day: String, now: Date, interval: TimeInterval) -> Date {
        let recent = now.addingTimeInterval(-interval)
        return DayKey.settled(day).map { min(recent, $0) } ?? recent
    }

    private static func isFinal(_ day: String, _ readAt: Date) -> Bool { DayKey.settled(day).map { readAt >= $0 } ?? false }

    // MARK: - Mesures gardées

    private func file(_ key: String) -> URL? { directory?.appending(path: key + ".json") }

    private func load<T: Decodable>(_ key: String) -> T? {
        file(key).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save(_ value: some Encodable, _ key: String) {
        guard let directory, let file = file(key), let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
