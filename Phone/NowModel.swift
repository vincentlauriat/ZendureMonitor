import Foundation
import Observation
import WidgetKit
import ZendureCore

/// Jeton du collecteur : le trousseau partagé dans l'app, un stockage en
/// mémoire dans les tests (qui ne touchent jamais au vrai jeton).
struct TokenStore {
    var read: () -> Keychain.ReadResult
    var save: (String) -> Bool
    var delete: () -> Void

    static var keychain: TokenStore {
        TokenStore(read: { Keychain.read(Keychain.collectorTokenAccount) },
                   save: { Keychain.save($0, Keychain.collectorTokenAccount) },
                   delete: { Keychain.delete(Keychain.collectorTokenAccount) })
    }
}

/// État de « Maintenant » : dernier échantillon du collecteur et courbes du jour.
/// Relevé seulement au premier plan (iOS ne permet pas de relevé continu en
/// arrière-plan) : `/now` toutes les 5 s, `/curves` du jour toutes les minutes.
@MainActor
@Observable
final class NowModel {
    enum Status: Equatable {
        case notConfigured
        case loading
        case live
        /// Le collecteur répond mais son dernier échantillon est ancien.
        case stale(seconds: Int)
        case unauthorized
        /// Le compte Zendure ne répond pas, ou demande de se reconnecter.
        case accountError(String)
        case unreachable(String)
    }

    /// Adresse spéciale : données fictives, sans réseau (captures, démonstration).
    static let demoServer = SharedStore.demoServer

    /// Adresse du collecteur. En changer efface l'état affiché (rien d'un autre
    /// collecteur ne reste à l'écran) et le jeton, qui appartenait à l'ancien hôte.
    /// Rangée dans l'App Group, où le widget la lit.
    var server: String {
        didSet {
            guard server != oldValue else { return }
            defaults.set(server, forKey: SharedStore.serverKey)
            sourceChanged()
            if !oldValue.isEmpty, oldValue != Self.demoServer, hasToken { saveToken("") }
        }
    }
    private(set) var hasToken: Bool
    /// Change à chaque jeton enregistré : les écrans rechargent ce qui avait été refusé.
    private(set) var tokenRevision = 0
    /// Source choisie ; nil tant qu'elle se déduit de l'adresse du collecteur.
    private var chosenKind: SharedStore.SourceKind?
    /// Compte Zendure connecté, qu'il soit la source affichée ou non.
    private(set) var account: ZendureAccount?
    private(set) var live: LiveReading?
    var now: CollectorNow? { live?.now }
    /// Mesures du jour, rafraîchies par le relevé.
    private(set) var today: MeasuredDay?
    var curves: DayCurves? { today?.curves }
    private(set) var status: Status = .notConfigured
    private(set) var updatedAt: Date?
    /// Session des requêtes au collecteur (remplacée dans les tests).
    var session: URLSession = CollectorClient.session

    private let defaults: UserDefaults
    private let tokens: TokenStore
    private let secrets: SecretStore
    private var isSigningIn = false
    private let makeAccount: (String) -> ZendureAccount
    private var token: String?
    private var lastCurvesFetch: Date = .distantPast

    /// `defaults` : ceux de l'App Group. `SharedStore.migrateAddress` y a rangé
    /// au lancement l'adresse de l'argument `-collectorServer` ; dans l'app, le
    /// domaine des arguments l'emporte de toute façon à la lecture.
    init(defaults: UserDefaults = SharedStore.defaults, tokens: TokenStore = .keychain,
         secrets: SecretStore = .keychain, makeAccount: ((String) -> ZendureAccount)? = nil) {
        self.defaults = defaults
        self.tokens = tokens
        self.secrets = secrets
        let makeAccount = makeAccount ?? { ZendureAccount(id: $0, secrets: secrets, defaults: defaults) }
        self.makeAccount = makeAccount
        chosenKind = defaults.string(forKey: SharedStore.sourceKey).flatMap(SharedStore.SourceKind.init)
        account = defaults.string(forKey: SharedStore.accountIDKey).map(makeAccount)
        server = defaults.string(forKey: SharedStore.serverKey) ?? ""
        let saved = tokens.read().value
        token = saved
        hasToken = saved != nil
    }

    var isConfigured: Bool { source != nil }
    var isDemo: Bool { sourceKind == .demo }

    var sourceKind: SharedStore.SourceKind? {
        if let chosenKind { return chosenKind }
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        return address.isEmpty ? nil : address == Self.demoServer ? .demo : .collector
    }

    /// Change de source ; l'adresse du collecteur et le compte restent enregistrés.
    func choose(_ kind: SharedStore.SourceKind) {
        guard kind != sourceKind else { return }
        chosenKind = kind
        defaults.set(kind.rawValue, forKey: SharedStore.sourceKey)
        sourceChanged()
    }

    /// Se connecte au compte Zendure et en fait la source. En cas de refus, rien ne change.
    func signIn(account name: String, password: String) async throws {
        isSigningIn = true
        defer { isSigningIn = false }
        let id = UUID().uuidString
        let fresh = makeAccount(id)
        try await fresh.signIn(.init(account: name.trimmingCharacters(in: .whitespacesAndNewlines), password: password))
        await account?.retire()
        account = fresh
        chosenKind = .account
        defaults.set(id, forKey: SharedStore.accountIDKey)
        defaults.set(SharedStore.SourceKind.account.rawValue, forKey: SharedStore.sourceKey)
        sourceChanged()
    }

    /// Le trousseau survit à la suppression de l'app, pas le reste : des identifiants
    /// que rien ne rattache à un compte sont effacés. À n'appeler que l'appareil
    /// déverrouillé, sinon les réglages paraîtraient absents.
    func forgetOrphanAccount() {
        guard account == nil, !isSigningIn, defaults.string(forKey: SharedStore.accountIDKey) == nil else { return }
        secrets.delete(ZendureAccount.credentialsKey)
        secrets.delete(ZendureAccount.sessionKey)
    }

    /// Zendure a refusé les identifiants gardés : il faut les saisir à nouveau.
    var needsSignIn: Bool {
        account.map { $0.id == defaults.string(forKey: ZendureAccount.refusedKey) } ?? false
    }

    /// Oublie le compte : identifiants, jeton et mesures gardées.
    func signOut() async {
        guard let old = account else { return }
        account = nil
        defaults.removeObject(forKey: SharedStore.accountIDKey)
        if sourceKind == .account { sourceChanged() }
        await old.signOut()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Rien de l'ancienne source ne reste à l'écran.
    private func sourceChanged() {
        SharedStore.clearLastSample(in: defaults)
        WidgetCenter.shared.reloadAllTimelines()
        live = nil
        today = nil
        updatedAt = nil
        lastCurvesFetch = .distantPast
        status = isConfigured ? .loading : .notConfigured
    }

    /// Source affichée : quand il change, les écrans rechargent tout. Vide sans source.
    var sourceID: String { source?.id ?? "" }

    /// Faux avec le compte Zendure, qui ne connaît ni le réseau ni toute la consommation.
    var measuresWholeHome: Bool { source?.measuresWholeHome ?? true }

    /// D'où lire les mesures ; nil tant que rien n'est configuré.
    var source: (any MeasureSource)? {
        switch sourceKind {
        case .demo: DemoSource()
        case .account: account
        case .collector, nil: client.map { CollectorSource(client: $0) }
        }
    }

    /// Client du collecteur configuré (nil sans adresse ou en démonstration).
    var client: CollectorClient? {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address != Self.demoServer, sourceKind == .collector else { return nil }
        return CollectorClient(server: address, token: token, session: session)
    }

    /// Autosuffisance depuis minuit (nil sans Smart CT suffisant).
    var selfSufficiency: Double? { today?.totals.selfSufficiency }

    /// Vrai quand la journée est mesurée mais que le Smart CT en couvre moins de
    /// la moitié : le taux manque pour cette raison, pas faute de relevé.
    var lacksMeterSamples: Bool {
        guard let totals = today?.totals else { return false }
        return totals.isMeasured && totals.lacksMeterSamples
    }

    func saveToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            tokens.delete()
            token = nil
        } else if tokens.save(trimmed) {
            token = trimmed
        }
        hasToken = token != nil
        tokenRevision += 1
        lastCurvesFetch = .distantPast
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Boucle de relevé ; annulée quand la vue quitte l'écran ou l'app le premier plan.
    func run() async {
        var failures = 0
        while !Task.isCancelled {
            await refresh()
            switch status {
            case .unreachable, .accountError, .unauthorized: failures += 1
            default: failures = 0
            }
            let interval = source?.liveInterval ?? 5
            let longest = source?.maxLiveInterval ?? interval
            try? await Task.sleep(for: .seconds(min(interval * pow(2, Double(min(failures, 10))), longest)))
        }
    }

    func refresh() async {
        if isDemo {
            loadDemo()
            return
        }
        guard let source else {
            status = .notConfigured
            return
        }
        let id = sourceID
        let key = DayKey.string(from: Date())
        if let shown = today, shown.curves.day != key {
            // Passé minuit, la veille n'est plus « aujourd'hui », même en panne.
            today = nil
            lastCurvesFetch = .distantPast
        }
        if now == nil { status = .loading }
        // Une réponse (ou une erreur) d'une source remplacée, ou d'une requête
        // annulée, ne touche pas à l'état.
        func isCurrent() -> Bool {
            !Task.isCancelled && id == sourceID
        }
        do {
            let sample = try await source.now()
            guard isCurrent() else { return }
            live = sample
            // Le compte date chaque mesure ; le collecteur, lui, est relevé en continu.
            updatedAt = source.measuresWholeHome ? Date() : Date(timeIntervalSince1970: TimeInterval(sample.now.ts))
            status = sample.now.age > 60 ? .stale(seconds: sample.now.age) : .live
        } catch {
            guard isCurrent(), (error as? URLError)?.code != .cancelled else { return }
            switch error {
            case CollectorClient.Failure.unauthorized:
                status = .unauthorized
            case CollectorClient.Failure.noSampleYet:
                status = .unreachable(String(localized: "Le collecteur n'a pas encore de mesure."))
            case let failure as ZendureAccount.Failure:
                status = .accountError(failure.localizedDescription)
            default:
                status = source.measuresWholeHome ? .unreachable(error.localizedDescription)
                    : .accountError(String(localized: "Zendure injoignable — \(error.localizedDescription)"))
            }
            return
        }
        if Date().timeIntervalSince(lastCurvesFetch) >= source.dayInterval {
            lastCurvesFetch = Date()
            do {
                if let day = try await source.day(key), id == sourceID { today = day }
            } catch {
                // Nouvel essai dans une minute au plus.
                if id == sourceID { lastCurvesFetch = Date().addingTimeInterval(60 - max(60, source.dayInterval)) }
            }
        }
    }

    private func loadDemo() {
        live = LiveReading(now: DemoData.now)
        today = MeasuredDay(curves: DemoData.curves())
        updatedAt = Date()
        status = .live
    }
}
