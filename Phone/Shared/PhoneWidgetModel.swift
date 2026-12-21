import Foundation
import WidgetKit
import ZendureCore

/// Ce que montre le widget à un instant donné.
struct PhoneWidgetEntry: TimelineEntry, Equatable {
    enum Content: Equatable {
        case sample(PhoneWidgetSample)
        /// Aucune adresse de collecteur : l'app n'a pas encore été réglée.
        case notConfigured
        /// Le collecteur ne répond pas et aucune mesure précédente n'est connue.
        case unavailable(String)
    }

    let date: Date
    let content: Content
}

/// Chiffres affichés, tirés d'un `/now` du collecteur.
struct PhoneWidgetSample: Equatable {
    enum Grid: Equatable {
        case fromGrid(Double)
        case toGrid(Double)
        /// Pas de Smart CT : le réseau n'est pas mesuré.
        case unmeasured
    }

    var soc: Double?
    var solar: Double
    var home: Double
    var grid: Grid
    /// Heure de la mesure (horloge du collecteur).
    var measuredAt: Date
    /// Mesure ancienne, ou dernière connue faute de réponse du collecteur.
    var stale: Bool

    init(_ now: CollectorNow, stale: Bool) {
        soc = now.soc
        solar = now.solar
        home = now.home
        if let export = now.exportToGrid, export > 1 {
            grid = .toGrid(export)
        } else if let draw = now.gridToHome {
            grid = .fromGrid(draw)
        } else {
            grid = .unmeasured
        }
        measuredAt = Date(timeIntervalSince1970: TimeInterval(now.ts))
        self.stale = stale
    }
}

/// Construction de l'entrée du widget, sans WidgetKit ni réseau (testée).
enum PhoneWidgetLoader {
    /// Au-delà, la mesure renvoyée par le collecteur est ancienne (relevé arrêté).
    static let staleAge = 5 * 60
    /// Rafraîchissement demandé ; iOS l'espace selon son budget.
    static let refreshInterval: TimeInterval = 15 * 60
    /// Délai de `/now` : un widget a peu de temps pour se construire.
    static let timeout: TimeInterval = 8

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Entrée pour `address` : `fetch` lit `/now` ; en cas d'échec, la dernière
    /// mesure valable du même collecteur est reprise, marquée ancienne.
    static func entry(date: Date, address: String, defaults: UserDefaults,
                      fetch: () async throws -> CollectorNow) async -> PhoneWidgetEntry {
        let server = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if server.isEmpty { return PhoneWidgetEntry(date: date, content: .notConfigured) }
        if server == SharedStore.demoServer { return demo(date: date) }
        do {
            let now = try await fetch()
            SharedStore.saveLastSample(now, server: server, in: defaults)
            return PhoneWidgetEntry(date: date, content: .sample(PhoneWidgetSample(now, stale: now.age > staleAge)))
        } catch {
            if let last = SharedStore.lastSample(for: server, in: defaults) {
                return PhoneWidgetEntry(date: date, content: .sample(PhoneWidgetSample(last, stale: true)))
            }
            return PhoneWidgetEntry(date: date, content: .unavailable(message(for: error)))
        }
    }

    /// Installation fictive, mesurée à l'instant.
    static func demo(date: Date) -> PhoneWidgetEntry {
        var now = DemoData.now
        now.ts = Int(date.timeIntervalSince1970)
        now.age = 0
        return PhoneWidgetEntry(date: date, content: .sample(PhoneWidgetSample(now, stale: false)))
    }

    static func message(for error: Error) -> String {
        switch error {
        case CollectorClient.Failure.unauthorized: String(localized: "Jeton refusé par le collecteur")
        case CollectorClient.Failure.noSampleYet: String(localized: "Le collecteur n'a pas encore de mesure.")
        default: String(localized: "Collecteur injoignable")
        }
    }
}

/// Textes du widget, en français quel que soit l'appareil (comme l'app).
enum PhoneWidgetFormat {
    static let locale = Locale(identifier: "fr_FR")

    /// « à 14:05 », ou « le 20 déc. à 14:05 » pour une mesure d'un autre jour.
    static func measureTime(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                                   calendar: calendar, timeZone: timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return "à \(time)" }
        let day = date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
            .day().month(.abbreviated))
        return "le \(day) à \(time)"
    }

    static func percent(_ soc: Double?) -> String {
        soc.map { "\(Int($0.rounded())) %" } ?? "–"
    }
}
