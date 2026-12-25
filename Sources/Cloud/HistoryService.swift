import Foundation
import ZendureCore

/// Orchestration de l'historique d'énergie : login app Zendure (identifiants
/// dans le Keychain), cache disque des jours déjà connus, récupération
/// séquentielle des jours manquants (l'API est privée et le cloud Zendure
/// fragile — on le ménage : un appel à la fois, petite pause entre deux).
///
/// Contrairement au chemin Cloud Key, ce service tient sa propre liste
/// d'appareils (celle du compte app) : l'historique fonctionne donc aussi
/// bien en mode local qu'en mode cloud.
@MainActor
final class HistoryService: ObservableObject {
    enum Phase: Equatable {
        case notConfigured          // pas d'identifiants app saisis
        case idle                   // prêt (ou terminé)
        case connecting             // login en cours
        case loading(done: Int, total: Int)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .notConfigured
    /// Appareils du compte app, connus après le premier login.
    @Published private(set) var devices: [ZendureAppAPI.AppDevice] = []
    /// Jours triés par date croissante, par id d'appareil app.
    @Published private(set) var days: [String: [EnergyDay]] = [:]
    /// Totaux vie entière, par id d'appareil app.
    @Published private(set) var lifetime: [String: [String: Double]] = [:]
    /// Journal de débogage : les derniers échanges HTTP avec l'API app
    /// (mot de passe masqué), affiché dans la fenêtre Historique.
    @Published private(set) var exchanges: [ZendureAppAPI.Exchange] = []
    /// Appareils du compte sans historique d'énergie (ex. SmartMeter 3CT :
    /// l'endpoint tdengine solarFlow lui répond la structure complète mais
    /// avec toutes les valeurs à 0) — masqués de la fenêtre, et leurs
    /// 365 jours ne sont jamais demandés.
    @Published private(set) var unsupported: Set<String> = []

    private var session: ZendureAppAPI.Session?
    private var exchangeCounter = 0
    private static let exchangeLimit = 50

    static let accountKeychainKey = "appAccount"
    static let passwordKeychainKey = "appPassword"

    /// Pause entre deux appels tdengine (ns) — 365 jours ≈ 1 min de fetch,
    /// mais une seule fois grâce au cache.
    private static let throttleNanoseconds: UInt64 = 150_000_000

    /// Dépendances remplacées dans les tests : réseau, trousseau, cache, heure.
    struct Dependencies {
        var data: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0, delegate: NoRedirect()) }
        var secret: (String) -> String? = { KeychainHelper.read(account: $0) }
        var loadCache: (String) -> [EnergyDay] = { HistoryCache.load(deviceId: $0) }
        var saveCache: ([EnergyDay], String) -> Void = { HistoryCache.save($0, deviceId: $1) }
        var now: () -> Date = { Date() }
    }

    private let dependencies: Dependencies

    init(dependencies: Dependencies = Dependencies()) {
        self.dependencies = dependencies
        if isConfigured { phase = .idle }
    }

    var isConfigured: Bool {
        dependencies.secret(Self.accountKeychainKey) != nil
            && dependencies.secret(Self.passwordKeychainKey) != nil
    }

    /// E-mail du compte enregistré (affiché dans Réglages → Avancé), nil sans
    /// identifiants. Le mot de passe, lui, ne quitte jamais le trousseau.
    var accountEmail: String? {
        guard isConfigured else { return nil }
        return dependencies.secret(Self.accountKeychainKey)
    }

    func saveCredentials(account: String, password: String) {
        KeychainHelper.save(account.trimmingCharacters(in: .whitespacesAndNewlines), account: Self.accountKeychainKey)
        KeychainHelper.save(password, account: Self.passwordKeychainKey)
        session = nil
        devices = []
        phase = .idle
    }

    func forgetCredentials() {
        KeychainHelper.delete(account: Self.accountKeychainKey)
        KeychainHelper.delete(account: Self.passwordKeychainKey)
        session = nil
        devices = []
        days = [:]
        lifetime = [:]
        unsupported = []
        phase = .notConfigured
    }

    /// La base API : celle du Cloud Key si configuré (même région), sinon EU.
    private var base: URL {
        if let token = dependencies.secret(KeychainHelper.cloudKeyAccount),
           let key = try? CloudKey.decode(token), ZendureAppAPI.isTrusted(key.apiUrl) {
            return key.apiUrl
        }
        return ZendureAppAPI.defaultBase
    }

    /// Charge `rangeDays` jours d'historique pour tous les appareils du
    /// compte app. Idempotent : un jour lu après sa fin n'est plus demandé ;
    /// aujourd'hui, et un jour lu avant sa fin, le sont à nouveau.
    func load(rangeDays: Int) async {
        guard isConfigured else {
            phase = .notConfigured
            return
        }
        if case .loading = phase { return }  // déjà en cours
        if phase == .connecting { return }

        // Un jeton gardé d'un essai précédent a pu expirer : une seule
        // reconnexion. Des identifiants refusés, eux, ne sont jamais renvoyés.
        let reusesSession = session != nil
        if await loadOnce(rangeDays: rangeDays), reusesSession {
            _ = await loadOnce(rangeDays: rangeDays)
        }
    }

    /// Vrai si le jeton a été refusé.
    private func loadOnce(rangeDays: Int) async -> Bool {
        do {
            let session = try await ensureSession()
            let dates = ZendureAppAPI.dateStrings(back: rangeDays, from: dependencies.now())
            guard !dates.isEmpty else { return false }

            // Plan de travail : jours manquants ou lus avant leur fin, par appareil.
            var plan: [(device: ZendureAppAPI.AppDevice, dates: [String])] = []
            for device in devices {
                if days[device.id] == nil {
                    days[device.id] = dependencies.loadCache(device.id)
                }
                plan.append((device, EnergyDay.datesToFetch(dates, cached: days[device.id] ?? [])))
            }
            guard !plan.isEmpty else {
                phase = .failed(String(localized: "Aucun appareil trouvé sur ce compte Zendure."))
                return false
            }

            let total = plan.reduce(0) { $0 + $1.dates.count } + plan.count  // + totaux vie entière
            var done = 0
            phase = .loading(done: done, total: total)

            var lastDeviceError: String?
            for item in plan {
                let doneBefore = done
                do {
                    // Sonde d'abord les totaux vie entière : un appareil qui
                    // n'en a pas (SmartMeter…) n'a pas d'historique — inutile
                    // de lui demander 365 jours, et sa carte est masquée.
                    let totalsData = try await send(
                        ZendureAppAPI.energyRequest(session: session, device: item.device, date: nil),
                        label: String(localized: "Totaux vie entière")
                    )
                    let totals = try ZendureAppAPI.parseEnergyFields(totalsData)
                    done += 1
                    // « Aucune donnée » = totaux sans signal ET aucun jour
                    // porteur. Le SmartMeter 3CT renvoie la structure solarFlow
                    // complète avec toutes les valeurs à 0 : des champs
                    // présents mais nuls ne comptent pas — les jours en cache
                    // récoltés avant ce filtre sont purgés.
                    let meaningfulDays = (days[item.device.id] ?? []).contains { ZendureAppAPI.hasEnergySignal($0.fields) }
                    if !ZendureAppAPI.hasEnergySignal(totals), !meaningfulDays {
                        unsupported.insert(item.device.id)
                        days[item.device.id] = []
                        dependencies.saveCache([], item.device.id)
                        done += item.dates.count
                        phase = .loading(done: done, total: total)
                        continue
                    }
                    unsupported.remove(item.device.id)
                    lifetime[item.device.id] = totals
                    phase = .loading(done: done, total: total)

                    var stored = days[item.device.id] ?? []
                    // Aussi en cas d'erreur en route : les jours déjà lus restent.
                    defer {
                        stored.sort { $0.date < $1.date }
                        days[item.device.id] = stored
                        dependencies.saveCache(stored, item.device.id)
                    }
                    for date in item.dates {
                        let fetchedAt = dependencies.now()
                        let data = try await send(
                            ZendureAppAPI.energyRequest(session: session, device: item.device, date: date),
                            label: String(localized: "Énergie \(date)")
                        )
                        let fields = try ZendureAppAPI.parseEnergyFields(data)
                        stored.removeAll { $0.date == date }
                        stored.append(EnergyDay(date: date, fields: fields,
                                                isFinal: EnergyDay.isFinal(date, fetchedAt: fetchedAt)))
                        done += 1
                        phase = .loading(done: done, total: total)
                        try? await Task.sleep(nanoseconds: Self.throttleNanoseconds)
                    }
                    // Filet après coup : si même les jours fraîchement
                    // récupérés sont vides et les totaux aussi, l'appareil
                    // n'a réellement pas d'historique.
                    if !ZendureAppAPI.hasEnergySignal(lifetime[item.device.id] ?? [:]),
                       !stored.contains(where: { ZendureAppAPI.hasEnergySignal($0.fields) }) {
                        unsupported.insert(item.device.id)
                    }
                } catch let error as ZendureAppAPI.APIError where error.isUnauthorized {
                    throw error  // jeton expiré : reconnexion au prochain essai
                } catch {
                    // Un appareil en échec ne condamne pas les autres.
                    lastDeviceError = error.localizedDescription
                    done = doneBefore + item.dates.count + 1
                    phase = .loading(done: done, total: total)
                }
            }
            if let lastDeviceError {
                phase = .failed(lastDeviceError)
            } else {
                phase = .idle
            }
            return false
        } catch {
            session = nil  // jeton possiblement expiré : re-login au prochain essai
            phase = .failed(error.localizedDescription)
            return (error as? ZendureAppAPI.APIError)?.isUnauthorized == true
        }
    }

    /// Les `rangeDays` derniers jours pour un appareil, prêts à tracer.
    func range(_ rangeDays: Int, deviceId: String) -> [EnergyDay] {
        let wanted = Set(ZendureAppAPI.dateStrings(back: rangeDays))
        return (days[deviceId] ?? []).filter { wanted.contains($0.date) }
    }

    func clearDebugLog() {
        exchanges = []
    }

    // MARK: - Internes

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Exécute une requête en journalisant l'échange (débogage) et en
    /// transformant les statuts HTTP non-2xx en erreurs lisibles.
    private func send(_ request: URLRequest, label: String) async throws -> Data {
        do {
            let (data, response) = try await dependencies.data(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Masqué avant d'être tronqué : la réponse de connexion porte le jeton.
            let body = String(ZendureAppAPI.redactedBody(data).prefix(4000))
            record(label: label, request: request, status: status, responseBody: body)
            guard (200..<300).contains(status) else {
                if status == 401 { throw ZendureAppAPI.APIError.unauthorized("HTTP 401") }
                throw Failure(message:
                    String(localized: "\(label) : HTTP \(status) — \(String(body.prefix(300)))")
                )
            }
            return data
        } catch let error where error is Failure || error is ZendureAppAPI.APIError {
            throw error
        } catch {
            record(label: label, request: request, status: 0,
                   responseBody: String(localized: "Erreur transport : \(error.localizedDescription)"))
            throw Failure(message:
                String(localized: "\(label) : \(error.localizedDescription)")
            )
        }
    }

    private func record(label: String, request: URLRequest, status: Int, responseBody: String) {
        exchangeCounter += 1
        exchanges.append(ZendureAppAPI.Exchange(
            id: exchangeCounter,
            date: Date(),
            label: label,
            method: request.httpMethod ?? "POST",
            url: request.url?.absoluteString ?? "?",
            status: status,
            requestBody: ZendureAppAPI.redactedBody(request.httpBody),
            responseBody: responseBody
        ))
        if exchanges.count > Self.exchangeLimit {
            exchanges.removeFirst(exchanges.count - Self.exchangeLimit)
        }
    }

    private func ensureSession() async throws -> ZendureAppAPI.Session {
        if let session { return session }
        guard let account = dependencies.secret(Self.accountKeychainKey),
              let password = dependencies.secret(Self.passwordKeychainKey) else {
            throw Failure(message: String(localized: "Identifiants app absents du trousseau."))
        }
        phase = .connecting
        let loginData = try await send(
            ZendureAppAPI.loginRequest(base: base, account: account, password: password),
            label: String(localized: "Login")
        )
        let new = try ZendureAppAPI.parseLogin(loginData)
        session = new
        let devicesData = try await send(
            ZendureAppAPI.appDeviceListRequest(base: base, session: new),
            label: String(localized: "Liste des appareils (app)")
        )
        devices = try ZendureAppAPI.parseAppDevices(devicesData)
        return new
    }
}
