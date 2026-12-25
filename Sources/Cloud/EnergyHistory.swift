import Foundation
import ZendureCore

/// Un jour d'historique d'énergie renvoyé par l'endpoint tdengine de l'API
/// privée de l'app Zendure. Les champs sont gardés bruts (clé → valeur) car
/// leur liste varie selon le productType (Hub 2000 : 4 champs, Hyper : 5…).
struct EnergyDay: Codable, Equatable, Identifiable {
    /// "yyyy-MM-dd"
    var date: String
    var fields: [String: Double]
    /// Lu une fois le jour terminé : ses totaux ne changent plus. Nil dans les
    /// caches d'avant la 3.6.1, qui ne disent pas quand un jour a été lu.
    var isFinal: Bool?

    /// Vrai si une lecture à `fetchedAt` voit le jour entier. Une heure de marge :
    /// les derniers relevés arrivent après minuit.
    static func isFinal(_ date: String, fetchedAt: Date) -> Bool {
        guard let start = DayKey.date(from: date),
              let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return false }
        return fetchedAt >= end.addingTimeInterval(3600)
    }

    /// Jours à demander : absents, ou reçus avant leur fin.
    static func datesToFetch(_ dates: [String], cached: [EnergyDay]) -> [String] {
        let final = Set(cached.filter { $0.isFinal == true }.map(\.date))
        return dates.filter { !final.contains($0) }
    }

    var id: String { date }

    /// Date réelle pour l'axe X des graphiques.
    var dateValue: Date? { DayKey.date(from: date) }
}

/// Libellés français des métriques d'historique connues (relevées dans le
/// module FHEM RP-Develop/Zendure). `batteryInput` et `batteryOutput` sont vus de
/// l'appareil : ce qui entre depuis la batterie est une décharge. Les clés inconnues restent affichables
/// telles quelles.
enum EnergyMetricCatalog {
    static let labels: [String: String] = [
        "solar": "Solaire",
        "home": "Maison",
        "batteryInput": "Décharge batterie",
        "batteryOutput": "Charge batterie",
        "gridInputTotal": "Réseau (charge secteur)",
        "acOutputTotal": "Sortie AC",
        "dcOutputTotal": "Sortie DC",
        "socketOutputTotal": "Prise",
        "gridDirectTotal": "Réseau direct",
        "outputToInverse": "Vers onduleur",
        "outputToBindDevice": "Vers appareil lié",
        "bindDeviceInput": "Depuis appareil lié",
    ]

    static func label(for key: String) -> String {
        labels[key] ?? key
    }
}

/// Cache disque des jours d'historique déjà récupérés — un fichier JSON par
/// appareil dans Application Support. Évite de re-télécharger 365 jours à
/// chaque lancement (les jours passés sont immuables, seul « aujourd'hui »
/// est refait).
enum HistoryCache {
    private static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("ZendureMonitor/history", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func file(for deviceId: String) -> URL? {
        // L'id est alphanumérique côté Zendure ; on filtre par prudence.
        let safe = deviceId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !safe.isEmpty else { return nil }
        return directory?.appendingPathComponent("\(safe).json")
    }

    static func load(deviceId: String) -> [EnergyDay] {
        guard let url = file(for: deviceId),
              let data = try? Data(contentsOf: url),
              let days = try? JSONDecoder().decode([EnergyDay].self, from: data)
        else { return [] }
        return days
    }

    static func save(_ days: [EnergyDay], deviceId: String) {
        guard let url = file(for: deviceId),
              let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
