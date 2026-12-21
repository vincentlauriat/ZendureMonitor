import Foundation
import ZendureCore

/// Réglages partagés par l'app et son widget dans l'App Group : l'adresse du
/// collecteur et la dernière mesure lue par le widget. Le jeton n'y est jamais :
/// il reste dans le trousseau (`Keychain`).
enum SharedStore {
    static let appGroup = "group.fr.lauriat.ZendureMonitor.phone"
    static let serverKey = "collectorServer"
    static let lastSampleKey = "widgetLastSample"
    /// Adresse spéciale : données fictives, sans réseau (captures, démonstration).
    static let demoServer = "demo"

    /// UserDefaults du groupe ; ceux de l'app quand le groupe manque (build non signé).
    static let defaults: UserDefaults = UserDefaults(suiteName: appGroup) ?? .standard

    /// Recopie dans le groupe l'adresse que les versions précédentes rangeaient
    /// dans les UserDefaults de l'app, puis l'y efface. Une adresse passée au
    /// lancement (`-collectorServer demo`, domaine des arguments) l'emporte.
    /// Vrai si l'adresse partagée a changé.
    @discardableResult
    static func migrateAddress(from legacy: UserDefaults, to shared: UserDefaults) -> Bool {
        guard legacy !== shared,
              let address = legacy.string(forKey: serverKey), !address.isEmpty else { return false }
        let fromArgument = legacy.volatileDomain(forName: UserDefaults.argumentDomain)[serverKey] != nil
        var changed = false
        if fromArgument || (shared.string(forKey: serverKey) ?? "").isEmpty,
           shared.string(forKey: serverKey) != address {
            shared.set(address, forKey: serverKey)
            changed = true
        }
        legacy.removeObject(forKey: serverKey)
        return changed
    }

    /// Dernière mesure valable lue par le widget, avec le collecteur d'où elle vient.
    struct StoredSample: Codable, Equatable {
        var server: String
        var sample: CollectorNow
    }

    static func saveLastSample(_ sample: CollectorNow, server: String, in defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(StoredSample(server: server, sample: sample)) else { return }
        defaults.set(data, forKey: lastSampleKey)
    }

    /// Nil quand rien n'est enregistré ou que la mesure vient d'un autre collecteur.
    static func lastSample(for server: String, in defaults: UserDefaults) -> CollectorNow? {
        guard let data = defaults.data(forKey: lastSampleKey),
              let stored = try? JSONDecoder().decode(StoredSample.self, from: data),
              stored.server == server else { return nil }
        return stored.sample
    }

    static func clearLastSample(in defaults: UserDefaults) {
        defaults.removeObject(forKey: lastSampleKey)
    }
}
