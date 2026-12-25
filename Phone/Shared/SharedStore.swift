import Foundation
import ZendureCore

/// Réglages partagés par l'app et son widget dans l'App Group : l'adresse du
/// collecteur et la dernière mesure lue par le widget. Le jeton n'y est jamais :
/// il reste dans le trousseau (`Keychain`).
enum SharedStore {
    static let appGroup = "group.fr.lauriat.ZendureMonitor.phone"
    static let serverKey = "collectorServer"
    /// Source choisie ; absente chez qui n'a jamais eu que le collecteur.
    static let sourceKey = "measureSource"
    /// Identifiant opaque du compte Zendure connecté.
    static let accountIDKey = "accountID"

    enum SourceKind: String, CaseIterable {
        case account, collector, demo
    }

    /// Source choisie, déduite de l'adresse du collecteur à défaut ; nil avant tout réglage.
    static func sourceKind(in defaults: UserDefaults) -> SourceKind? {
        if let kind = defaults.string(forKey: sourceKey).flatMap(SourceKind.init) { return kind }
        let address = (defaults.string(forKey: serverKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return address.isEmpty ? nil : address == demoServer ? .demo : .collector
    }

    static let lastSampleKey = "widgetLastSample"
    /// Adresse spéciale : données fictives, sans réseau (captures, démonstration).
    static let demoServer = "demo"

    /// UserDefaults du groupe. `UserDefaults(suiteName:)` ne rend nil que pour un
    /// nom réservé (identifiant de l'app, NSGlobalDomain) : le repli ne sert pas.
    /// Sans l'entitlement App Group (build non signé), le domaine obtenu est
    /// privé à l'app : elle fonctionne, mais le widget n'y lit rien.
    static let defaults: UserDefaults = UserDefaults(suiteName: appGroup) ?? .standard

    /// Adresse passée au lancement (`-collectorServer demo`), lue dans le seul
    /// domaine des arguments.
    static var launchArgumentAddress: String? {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[serverKey] as? String
    }

    /// Range dans le domaine persistant du groupe l'adresse passée au lancement,
    /// sinon celle que les versions précédentes gardaient dans les UserDefaults
    /// de l'app (`legacyDomain`), quand le groupe n'en a pas encore. Chaque
    /// valeur est lue dans son domaine : `string(forKey:)` verrait aussi le
    /// domaine des arguments, qui masquerait ce que le groupe contient vraiment.
    /// L'ancienne adresse n'est effacée qu'une fois le groupe pourvu.
    /// Vrai si l'adresse enregistrée dans le groupe a changé.
    @discardableResult
    static func migrateAddress(from legacy: UserDefaults, domain legacyDomain: String,
                               to shared: UserDefaults, domain sharedDomain: String,
                               argument: String?) -> Bool {
        guard legacy !== shared, legacyDomain != sharedDomain else { return false }
        func stored() -> String {
            (shared.persistentDomain(forName: sharedDomain)?[serverKey] as? String) ?? ""
        }
        let old = (legacy.persistentDomain(forName: legacyDomain)?[serverKey] as? String) ?? ""
        let launch = argument ?? ""
        let target = !launch.isEmpty ? launch : (stored().isEmpty && !old.isEmpty ? old : nil)
        var changed = false
        if let target, target != stored() {
            shared.set(target, forKey: serverKey)
            changed = true
        }
        if !old.isEmpty, !stored().isEmpty {
            legacy.removeObject(forKey: serverKey)
        }
        return changed
    }

    /// Dernière mesure valable lue par le widget, avec le collecteur d'où elle vient.
    struct StoredSample: Codable, Equatable {
        var server: String
        var sample: CollectorNow
        /// Batteries absentes de la mesure (compte Zendure).
        var silentDevices: Int?
    }

    static func saveLastSample(_ sample: CollectorNow, silentDevices: Int = 0, server: String, in defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(StoredSample(server: server, sample: sample, silentDevices: silentDevices)) else { return }
        defaults.set(data, forKey: lastSampleKey)
    }

    /// Nil quand rien n'est enregistré ou que la mesure vient d'un autre collecteur.
    static func lastSample(for server: String, in defaults: UserDefaults) -> CollectorNow? {
        lastReading(for: server, in: defaults)?.now
    }

    static func lastReading(for server: String, in defaults: UserDefaults) -> LiveReading? {
        guard let data = defaults.data(forKey: lastSampleKey),
              let stored = try? JSONDecoder().decode(StoredSample.self, from: data),
              stored.server == server else { return nil }
        return LiveReading(now: stored.sample, silentDevices: stored.silentDevices ?? 0)
    }

    static func clearLastSample(in defaults: UserDefaults) {
        defaults.removeObject(forKey: lastSampleKey)
    }
}
