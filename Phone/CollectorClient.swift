import Foundation
import ZendureCore

/// Lecture du collecteur 24/7 (`Scripts/collector`) : `/now` et `/curves`.
/// Le jeton facultatif part en `Bearer` ; aucune redirection n'est suivie
/// pour qu'il ne parte jamais vers un autre hôte.
struct CollectorClient: Sendable {
    enum Failure: LocalizedError, Equatable {
        case badAddress
        case unauthorized
        case noSampleYet
        case badSettings
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .badAddress: String(localized: "Adresse du collecteur invalide")
            case .unauthorized: String(localized: "Jeton refusé par le collecteur")
            case .noSampleYet: String(localized: "Le collecteur n'a pas encore de mesure.")
            case .badSettings:
                String(localized: "Installation illisible : mets à jour l'app iPhone pour lire celle envoyée par le Mac.")
            case .http(let code): String(localized: "Le collecteur a répondu \(code)")
            }
        }
    }

    let server: String
    let token: String?
    var session: URLSession = CollectorClient.session

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    func now() async throws -> CollectorNow {
        try JSONDecoder().decode(CollectorNow.self, from: try await get("/now"))
    }

    func curves(day: String) async throws -> DayCurves {
        try JSONDecoder().decode(DayCurves.self, from: try await get("/curves?day=\(day)"))
    }

    /// Totaux par jour entre deux jours inclus (`YYYY-MM-DD`).
    func totals(from: String, to: String) async throws -> [DayTotals] {
        try JSONDecoder().decode([DayTotals].self, from: try await get("/totals?from=\(from)&to=\(to)"))
    }

    /// Installation publiée par le Mac (`/settings`) ; nil tant qu'il ne l'a pas
    /// envoyée — ou quand le collecteur ne connaît pas la route (voir
    /// `CollectorHealth.supportsSettings` pour les distinguer).
    func settings() async throws -> InstallationSettings? {
        let data: Data
        do {
            data = try await get("/settings")
        } catch Failure.http(404) {
            return nil
        }
        guard let settings = InstallationSettings.decode(data) else { throw Failure.badSettings }
        return settings
    }

    func health() async throws -> CollectorHealth {
        try JSONDecoder().decode(CollectorHealth.self, from: try await get("/health"))
    }

    /// Adresse saisie (« hôte:port », avec ou sans « http:// ») → URL de la route.
    static func url(server: String, path: String) -> URL? {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if !base.contains("://") { base = "http://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + path)
    }

    private func get(_ path: String) async throws -> Data {
        guard let url = Self.url(server: server, path: path) else { throw Failure.badAddress }
        var request = URLRequest(url: url)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return data
        case 401: throw Failure.unauthorized
        case 503 where path == "/now": throw Failure.noSampleYet
        default: throw Failure.http(status)
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

/// Santé du collecteur (`/health`) : dernier relevé et dernière erreur.
struct CollectorHealth: Decodable, Equatable {
    var ok: Bool
    var devices: [String]
    var ct: String?
    var lastSample: Int?
    var lastError: String?
    /// Routes ajoutées depuis la première version (absent d'un collecteur plus ancien).
    var features: [String]?

    /// Le collecteur connaît `/settings` : sinon il est à mettre à jour.
    var supportsSettings: Bool { features?.contains("settings") == true }
}
