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
            SharedStore.clearLastSample(in: defaults)
            WidgetCenter.shared.reloadAllTimelines()
            now = nil
            today = nil
            updatedAt = nil
            lastCurvesFetch = .distantPast
            status = server.trimmingCharacters(in: .whitespaces).isEmpty ? .notConfigured : .loading
            if !oldValue.isEmpty, oldValue != Self.demoServer, hasToken { saveToken("") }
        }
    }
    private(set) var hasToken: Bool
    /// Change à chaque jeton enregistré : les écrans rechargent ce qui avait été refusé.
    private(set) var tokenRevision = 0
    private(set) var now: CollectorNow?
    /// Mesures du jour, rafraîchies par le relevé.
    private(set) var today: MeasuredDay?
    var curves: DayCurves? { today?.curves }
    private(set) var status: Status = .notConfigured
    private(set) var updatedAt: Date?
    /// Session des requêtes au collecteur (remplacée dans les tests).
    var session: URLSession = CollectorClient.session

    private let defaults: UserDefaults
    private let tokens: TokenStore
    private var token: String?
    private var lastCurvesFetch: Date = .distantPast

    /// `defaults` : ceux de l'App Group. `SharedStore.migrateAddress` y a rangé
    /// au lancement l'adresse de l'argument `-collectorServer` ; dans l'app, le
    /// domaine des arguments l'emporte de toute façon à la lecture.
    init(defaults: UserDefaults = SharedStore.defaults, tokens: TokenStore = .keychain) {
        self.defaults = defaults
        self.tokens = tokens
        server = defaults.string(forKey: SharedStore.serverKey) ?? ""
        let saved = tokens.read().value
        token = saved
        hasToken = saved != nil
    }

    var isConfigured: Bool { !server.trimmingCharacters(in: .whitespaces).isEmpty }
    var isDemo: Bool { server.trimmingCharacters(in: .whitespaces) == Self.demoServer }

    /// Source affichée : quand il change, les écrans rechargent tout. Vide sans source.
    var sourceID: String { server.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// D'où lire les mesures ; nil tant que rien n'est configuré.
    var source: (any MeasureSource)? {
        if isDemo { return DemoSource() }
        return client.map { CollectorSource(client: $0) }
    }

    /// Client du collecteur configuré (nil sans adresse ou en démonstration).
    var client: CollectorClient? {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address != Self.demoServer else { return nil }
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
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(source?.liveInterval ?? 5))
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
        if now == nil { status = .loading }
        // Une réponse (ou une erreur) d'une source remplacée, ou d'une requête
        // annulée, ne touche pas à l'état.
        func isCurrent() -> Bool {
            !Task.isCancelled && id == sourceID
        }
        do {
            let sample = try await source.now()
            guard isCurrent() else { return }
            now = sample
            updatedAt = Date()
            status = sample.age > 60 ? .stale(seconds: sample.age) : .live
        } catch {
            guard isCurrent(), (error as? URLError)?.code != .cancelled else { return }
            switch error {
            case CollectorClient.Failure.unauthorized:
                status = .unauthorized
            case CollectorClient.Failure.noSampleYet:
                status = .unreachable(String(localized: "Le collecteur n'a pas encore de mesure."))
            default:
                status = .unreachable(error.localizedDescription)
            }
            return
        }
        if Date().timeIntervalSince(lastCurvesFetch) >= source.dayInterval {
            lastCurvesFetch = Date()
            if let day = try? await source.day(DayKey.string(from: Date())), id == sourceID {
                today = day
            }
        }
    }

    private func loadDemo() {
        now = DemoData.now
        today = MeasuredDay(curves: DemoData.curves())
        updatedAt = Date()
        status = .live
    }
}
