import Foundation
import Observation
import ZendureCore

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
    static let demoServer = "demo"

    /// Adresse du collecteur. En changer efface l'état affiché (rien d'un autre
    /// collecteur ne reste à l'écran) et le jeton, qui appartenait à l'ancien hôte.
    var server: String {
        didSet {
            guard server != oldValue else { return }
            defaults.set(server, forKey: "collectorServer")
            now = nil
            curves = nil
            updatedAt = nil
            lastCurvesFetch = .distantPast
            status = server.trimmingCharacters(in: .whitespaces).isEmpty ? .notConfigured : .loading
            if !oldValue.isEmpty, oldValue != Self.demoServer, hasToken { saveToken("") }
        }
    }
    private(set) var hasToken: Bool
    private(set) var now: CollectorNow?
    private(set) var curves: DayCurves?
    private(set) var status: Status = .notConfigured
    private(set) var updatedAt: Date?
    /// Session des requêtes au collecteur (remplacée dans les tests).
    var session: URLSession = CollectorClient.session

    private let defaults: UserDefaults
    private var token: String?
    private var lastCurvesFetch: Date = .distantPast

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let address = defaults.string(forKey: "collectorServer") ?? ""
        server = address
        // Une adresse passée au lancement (-collectorServer) est gardée ensuite.
        if !address.isEmpty { defaults.set(address, forKey: "collectorServer") }
        let saved = Keychain.read(Keychain.collectorTokenAccount)
        token = saved
        hasToken = saved != nil
    }

    var isConfigured: Bool { !server.trimmingCharacters(in: .whitespaces).isEmpty }
    var isDemo: Bool { server.trimmingCharacters(in: .whitespaces) == Self.demoServer }

    /// Client du collecteur configuré (nil sans adresse ou en démonstration).
    var client: CollectorClient? {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address != Self.demoServer else { return nil }
        return CollectorClient(server: address, token: token, session: session)
    }

    /// Autosuffisance depuis minuit (nil sans Smart CT suffisant).
    var selfSufficiency: Double? { curves.map { DayTotals(curves: $0).selfSufficiency } ?? nil }

    func saveToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(Keychain.collectorTokenAccount)
            token = nil
        } else if Keychain.save(trimmed, Keychain.collectorTokenAccount) {
            token = trimmed
        }
        hasToken = token != nil
        lastCurvesFetch = .distantPast
    }

    /// Boucle de relevé ; annulée quand la vue quitte l'écran ou l'app le premier plan.
    func run() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func refresh() async {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else {
            status = .notConfigured
            return
        }
        if address == Self.demoServer {
            loadDemo()
            return
        }
        if now == nil { status = .loading }
        let client = CollectorClient(server: address, token: token, session: session)
        // Une réponse (ou une erreur) d'une adresse remplacée, ou d'une requête
        // annulée, ne touche pas à l'état.
        func isCurrent() -> Bool {
            !Task.isCancelled && address == server.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let sample = try await client.now()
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
        if Date().timeIntervalSince(lastCurvesFetch) >= 60 {
            lastCurvesFetch = Date()
            if let day = try? await client.curves(day: DayKey.string(from: Date())),
               address == server.trimmingCharacters(in: .whitespacesAndNewlines) {
                curves = day
            }
        }
    }

    private func loadDemo() {
        now = DemoData.now
        curves = DemoData.curves()
        updatedAt = Date()
        status = .live
    }
}
