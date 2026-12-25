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
    /// Appareils sans pack ni niveau : compteurs, ou batteries éteintes.
    private var packless: Set<String> = []
    private var dayTasks: [String: Task<MeasuredDay?, Error>] = [:]
    private var days: [String: (day: MeasuredDay?, readAt: Date, isFinal: Bool)] = [:]
    private var ranges: [String: (totals: [String: ZendureAppAPI.DailyTotals], readAt: Date, isFinal: Bool)] = [:]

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

    /// Exemplaire partagé du widget, dont les rafraîchissements peuvent se croiser :
    /// ils ne doivent pas se connecter chacun de leur côté.
    static func shared(id: String, urlSession: URLSession) -> ZendureAccount {
        sharedLock.withLock {
            if let current = sharedAccount, current.id == id { return current }
            let account = ZendureAccount(id: id, urlSession: urlSession)
            sharedAccount = account
            return account
        }
    }
    private static let sharedLock = NSLock()
    private nonisolated(unsafe) static var sharedAccount: ZendureAccount?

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

    /// Session valable, hors des jetons `refused` que Zendure vient de refuser.
    /// `isNew` : tirée d'une connexion faite pendant cet appel. Les demandes
    /// simultanées partagent une seule connexion.
    private func currentSession(refused: Set<String>) async throws -> (session: ZendureAppAPI.Session, isNew: Bool) {
        guard !closed else { throw CancellationError() }
        guard defaults.string(forKey: Self.refusedKey) != id else { throw Failure.signInRequired }
        if let session, !refused.contains(session.accessToken) { return (session, false) }
        // L'app ou le widget a pu se reconnecter entre-temps.
        if let stored = storedSession(), !refused.contains(stored.accessToken) {
            session = stored
            return (stored, false)
        }
        if let loginTask { return (try await loginTask.value, true) }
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
            return (fresh, true)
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

    /// Tout refus explicite de Zendure vaut « identifiants à revoir », même d'un
    /// code inconnu : renvoyer un mot de passe refusé pourrait bloquer le compte.
    /// Une panne (HTTP) n'est pas un refus.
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
        } catch Failure.http(let code) where [400, 422].contains(code) {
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

    /// Envoie puis lit une réponse. Un jeton refusé est remplacé : d'abord par celui
    /// qu'a pu garder l'autre processus, puis par une connexion, une seule.
    private func call<T>(_ request: (ZendureAppAPI.Session) -> URLRequest,
                         _ parse: (Data) throws -> T) async throws -> T {
        var refused: Set<String> = []
        for _ in 0..<3 {
            let (session, isNew) = try await currentSession(refused: refused)
            do {
                return try parse(try await Self.send(request(session), urlSession: urlSession))
            } catch let error as ZendureAppAPI.APIError where error.isUnauthorized {
                guard !isNew else {
                    // Un jeton tout neuf refusé : insister ne servirait à rien.
                    refuse()
                    throw Failure.signInRequired
                }
                refused.insert(session.accessToken)
            }
        }
        throw Failure.unexpected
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
        packless = []  // une batterie éteinte a pu revenir
        return list
    }

    // MARK: - État en direct

    func now() async throws -> LiveReading {
        do { return try await readNow() } catch { throw Self.shown(error) }
    }

    private func readNow() async throws -> LiveReading {
        let candidates = try await deviceList().filter { !Self.isMeter($0) }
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
                    // Déjà vue comme batterie, elle est muette ; sinon, sans doute un compteur.
                    if packs[device.id] != nil {
                        batteries.append(BatteryInfo(model: model, isVerified: verified))
                    } else {
                        packless.insert(device.id)
                    }
                    continue
                }
                packless.remove(device.id)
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

    private static func isMeter(_ device: ZendureAppAPI.AppDevice) -> Bool {
        device.model?.lowercased().contains("meter") == true
    }

    private struct Installation {
        /// `isBattery` faux : ni pack ni niveau en direct ; ne compte que si des
        /// mesures prouvent le contraire.
        var devices: [(device: ZendureAppAPI.AppDevice, packs: Int, isBattery: Bool)]
        /// Tous les appareils ont pu être identifiés.
        var isComplete: Bool
    }

    private func installation() async throws -> Installation {
        let list = try await deviceList().filter { !Self.isMeter($0) }
        func known(_ device: ZendureAppAPI.AppDevice) -> Bool { packs[device.id] != nil || packless.contains(device.id) }
        if !list.allSatisfy(known) {
            do { _ = try await readNow() } catch Failure.signInRequired { throw Failure.signInRequired } catch {
                // Aucun état lisible : les courbes, elles, le sont peut-être.
                guard !closed, !Task.isCancelled else { throw CancellationError() }
            }
        }
        guard !list.isEmpty else { throw Failure.noBattery }
        return Installation(devices: list.map { ($0, packs[$0.id] ?? 1, !packless.contains($0.id)) },
                            isComplete: list.allSatisfy(known))
    }

    /// Une lecture définitive : faite après la fin du jour, tous les appareils
    /// identifiés, et sans batterie manquante, à moins que Zendure n'ait eu trois
    /// jours pour recevoir ses mesures.
    private static func isFinal(_ day: String, readAt: Date, isComplete: Bool, hasGaps: Bool) -> Bool {
        guard isComplete, let settled = DayKey.settled(day) else { return false }
        return readAt >= (hasGaps ? settled.addingTimeInterval(3 * 86_400) : settled)
    }

    private func isFresh(_ readAt: Date, _ isFinal: Bool) -> Bool {
        isFinal || clock().timeIntervalSince(readAt) < dayInterval
    }

    /// Les jours se découpent selon le fuseau : une lecture en voyage n'est pas
    /// celle de la maison.
    private static func key(_ name: String) -> String {
        name + "-" + TimeZone.current.identifier.replacingOccurrences(of: "/", with: "_")
    }

    // MARK: - Un jour

    func day(_ day: String) async throws -> MeasuredDay? {
        let key = Self.key("day-\(day)")
        if let known = days[key], isFresh(known.readAt, known.isFinal) { return known.day }
        if let kept: MeasuredDay = load(key) {
            days[key] = (kept, clock(), true)
            return kept
        }
        do {
            if let running = dayTasks[key] { return try await running.value }
            let task = Task { try await self.readDay(day, key) }
            dayTasks[key] = task
            defer { dayTasks[key] = nil }
            return try await task.value
        } catch { throw Self.shown(error) }
    }

    private func readDay(_ day: String, _ key: String) async throws -> MeasuredDay? {
        let readAt = clock()
        let installation = try await installation()
        // Une batterie manquante fausserait la somme : l'échec d'une seule arrête tout.
        let read = try await withThrowingTaskGroup(of: (day: ZendureAppAPI.DeviceDay, packs: Int, isBattery: Bool).self) { group in
            for (device, packs, isBattery) in installation.devices {
                group.addTask {
                    async let energy = self.call({ ZendureAppAPI.energyRequest(session: $0, device: device, date: day, minutes: true) }, Self.checked)
                    async let level = self.call({ ZendureAppAPI.levelRequest(session: $0, device: device, date: day) }, Self.checked)
                    return (try ZendureAppAPI.parseDay(day, energy: try await energy, level: try await level), packs, isBattery)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        let result = ZendureAppAPI.combinedDay(day, batteries: read.filter { $0.isBattery || $0.day.isMeasured }.map { ($0.day, $0.packs) }).map {
            MeasuredDay(curves: $0.curves, totals: $0.totals, hidden: $0.hidden, silentDevices: $0.silentDevices)
        }
        let isFinal = Self.isFinal(day, readAt: readAt, isComplete: installation.isComplete, hasGaps: result?.silentDevices != 0)
        days[key] = (result, readAt, isFinal)
        if let result, isFinal { save(result, key) }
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
            // Réunis par batterie sur toute la plage : une batterie muette un mois
            // entier ne se voit qu'à côté des autres mois.
            var batteries: [String: ZendureAppAPI.DailyTotals] = [:]
            for chunk in Self.chunks(from: from, to: to) {
                for (id, totals) in try await chunkTotals(from: chunk.from, to: chunk.to) {
                    batteries[id, default: .init(days: [], hidden: [])].days += totals.days
                    batteries[id]?.hidden.formUnion(totals.hidden)
                }
            }
            let combined = ZendureAppAPI.combinedTotals(Array(batteries.values))
            return MeasuredDays(days: Dictionary(combined.days.map { ($0.day, $0) }, uniquingKeysWith: { $1 }),
                                hidden: combined.hidden, incompleteDays: combined.incompleteDays)
        } catch { throw Self.shown(error) }
    }

    private func chunkTotals(from: String, to: String) async throws -> [String: ZendureAppAPI.DailyTotals] {
        let key = Self.key("totals-\(from)-\(to)")
        if let known = ranges[key], isFresh(known.readAt, known.isFinal) { return known.totals }
        if let kept: [String: ZendureAppAPI.DailyTotals] = load(key) {
            ranges[key] = (kept, clock(), true)
            return kept
        }
        let readAt = clock()
        let installation = try await installation()
        let result = try await withThrowingTaskGroup(of: (String, ZendureAppAPI.DailyTotals).self) { group in
            for (device, _, _) in installation.devices {
                group.addTask {
                    async let energy = self.call({ ZendureAppAPI.dailyTotalsRequest(session: $0, device: device, from: from, to: to) }, Self.checked)
                    async let levels = self.call({ ZendureAppAPI.dailyLevelsRequest(session: $0, device: device, from: from, to: to) }, Self.checked)
                    return (device.id, try ZendureAppAPI.parseDailyTotals(energy: try await energy, levels: try await levels, now: readAt))
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        // Une batterie sans aucun jour sur la plage est une absence elle aussi.
        let isSilent = installation.devices.contains { $0.isBattery && result[$0.device.id]?.days.isEmpty != false }
        let hasGaps = isSilent || !ZendureAppAPI.combinedTotals(Array(result.values)).incompleteDays.isEmpty
        let isFinal = Self.isFinal(to, readAt: readAt, isComplete: installation.isComplete, hasGaps: hasGaps)
        ranges[key] = (result, readAt, isFinal)
        if isFinal { save(result, key) }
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
