import Foundation
import Security

/// Jeton du collecteur dans le trousseau de l'iPhone, jamais dans UserDefaults.
/// Partagé avec le widget par le groupe de trousseau de l'app : c'est aussi son
/// identifiant d'application, où les jetons déjà enregistrés se trouvent.
enum Keychain {
    private static let service = "fr.lauriat.ZendureMonitor"
    static let collectorTokenAccount = "collectorToken"
    /// `$(AppIdentifierPrefix)fr.lauriat.ZendureMonitor.phone` des entitlements.
    /// Un groupe explicite exige un build signé : non signé, toute requête rend
    /// `errSecMissingEntitlement` (-34018), vu comme `.unavailable`.
    static let accessGroup = "KFLACS69T9.fr.lauriat.ZendureMonitor.phone"
    /// Lisible après le premier déverrouillage depuis le démarrage : le widget
    /// se rafraîchit aussi téléphone verrouillé. Jamais copié vers un autre
    /// appareil ni dans une sauvegarde.
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    enum ReadResult: Equatable {
        case found(String)
        /// Aucun jeton enregistré.
        case absent
        /// Trousseau illisible : verrouillé avant le premier déverrouillage
        /// (`errSecInteractionNotAllowed`, ou jeton pas encore migré), entitlement
        /// manquant… Le jeton existe peut-être.
        case unavailable(OSStatus)

        var value: String? {
            if case .found(let value) = self { value } else { nil }
        }
    }

    static func read(_ account: String) -> ReadResult {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
                return .unavailable(errSecDecode)
            }
            return .found(value)
        case errSecItemNotFound:
            return .absent
        default:
            return .unavailable(status)
        }
    }

    /// Vrai si le jeton est bien enregistré.
    @discardableResult
    static func save(_ value: String, _ account: String) -> Bool {
        SecItemDelete(base(account) as CFDictionary)
        var attributes = base(account)
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = accessibility
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    /// Un jeton enregistré par une version précédente (lisible appareil
    /// déverrouillé seulement) passe à l'accessibilité du widget. Sans effet
    /// quand il n'y a pas de jeton ou qu'il est déjà migré. Appelée à chaque
    /// retour au premier plan : un échec (trousseau illisible) est repris la
    /// fois suivante. Vrai si le jeton vient de changer d'accessibilité.
    @discardableResult
    static func migrateAccessibility(_ account: String) -> Bool {
        var query = base(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let attributes = item as? [String: Any],
              attributes[kSecAttrAccessible as String] as? String != accessibility as String else { return false }
        // Pas de repli supprimer-puis-ajouter : un ajout refusé perdrait le jeton.
        return SecItemUpdate(base(account) as CFDictionary,
                             [kSecAttrAccessible as String: accessibility] as CFDictionary) == errSecSuccess
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: accessGroup]
    }
}
