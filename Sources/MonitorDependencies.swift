import Foundation
import UserNotifications
import WidgetKit
import ZendureCore

// Points d'injection de Monitor : en production, chaque protocole est servi
// par l'implémentation système ci-dessous (comportement inchangé) ; les tests
// de caractérisation passent des doublures (réseau, horloge, notifications,
// widgets, trousseau) pour ne jamais toucher aux singletons système — dont
// certains, comme UNUserNotificationCenter, plantent hors d'une app.

/// Transport HTTP du mode local, du Smart CT et du collecteur 24/7.
protocol HTTPTransport: Sendable {
    func data(from url: URL) async throws -> (Data, URLResponse)
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
    /// Requête porteuse d'un secret : une redirection (3xx) n'est jamais
    /// suivie, pour que le jeton ne parte pas vers un autre hôte.
    func dataWithoutRedirects(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension HTTPTransport {
    func dataWithoutRedirects(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

/// Refuse toute redirection : la réponse 3xx est rendue telle quelle.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// Transport réel : une URLSession éphémère, timeout de 5 s par requête.
struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    init(session: URLSession = URLSessionTransport.makeDefaultSession()) {
        self.session = session
    }

    static func makeDefaultSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    func data(from url: URL) async throws -> (Data, URLResponse) {
        try await session.data(from: url)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    func dataWithoutRedirects(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: NoRedirectDelegate())
    }
}

/// Notifications utilisateur (alertes batterie, panne, record…).
protocol Notifier {
    func add(identifier: String, title: String, body: String)
    func requestAuthorization()
    /// Rappelle `completion` sur le main thread : true si macOS a refusé
    /// les notifications à l'app.
    func fetchAuthorizationDenied(_ completion: @escaping (Bool) -> Void)
}

/// Centre de notifications système — `UNUserNotificationCenter.current()`
/// n'est résolu qu'à l'appel, jamais à la construction.
struct SystemNotifier: Notifier {
    func add(identifier: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        )
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func fetchAuthorizationDenied(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let denied = settings.authorizationStatus == .denied
            DispatchQueue.main.async { completion(denied) }
        }
    }
}

/// Publication vers le widget : instantané dans l'App Group + rechargement
/// des timelines WidgetKit.
protocol WidgetReloader {
    func writeSnapshot(_ snapshot: WidgetSnapshot)
    func reloadAllTimelines()
}

struct SystemWidgetReloader: WidgetReloader {
    func writeSnapshot(_ snapshot: WidgetSnapshot) {
        WidgetSnapshotStore.write(snapshot)
    }

    func reloadAllTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Stockage des secrets (Cloud Key).
protocol CredentialStore {
    func read(account: String) -> String?
    func save(_ value: String, account: String)
    func delete(account: String)
}

struct KeychainCredentialStore: CredentialStore {
    func read(account: String) -> String? { KeychainHelper.read(account: account) }
    func save(_ value: String, account: String) { KeychainHelper.save(value, account: account) }
    func delete(account: String) { KeychainHelper.delete(account: account) }
}
