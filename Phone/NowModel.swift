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

    var server: String {
        didSet { defaults.set(server, forKey: "collectorServer") }
    }
    private(set) var hasToken: Bool
    private(set) var now: CollectorNow?
    private(set) var curves: DayCurves?
    private(set) var status: Status = .notConfigured
    private(set) var updatedAt: Date?

    private let defaults: UserDefaults
    private var token: String?
    private var lastCurvesFetch: Date = .distantPast

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        server = defaults.string(forKey: "collectorServer") ?? ""
        let saved = Keychain.read(Keychain.collectorTokenAccount)
        token = saved
        hasToken = saved != nil
    }

    var isConfigured: Bool { !server.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Autosuffisance depuis minuit (nil sans Smart CT suffisant).
    var selfSufficiency: Double? { curves.map { DayTotals(curves: $0).selfSufficiency } ?? nil }

    func saveToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(Keychain.collectorTokenAccount)
            token = nil
        } else {
            Keychain.save(trimmed, Keychain.collectorTokenAccount)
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
        let client = CollectorClient(server: address, token: token)
        do {
            let sample = try await client.now()
            guard address == server.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            now = sample
            updatedAt = Date()
            status = sample.age > 60 ? .stale(seconds: sample.age) : .live
        } catch CollectorClient.Failure.unauthorized {
            status = .unauthorized
            return
        } catch CollectorClient.Failure.noSampleYet {
            status = .unreachable(String(localized: "Le collecteur n'a pas encore de mesure."))
            return
        } catch {
            status = .unreachable(error.localizedDescription)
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
