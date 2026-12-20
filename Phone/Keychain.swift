import Foundation
import Security

/// Jeton du collecteur dans le trousseau de l'iPhone, jamais dans UserDefaults.
enum Keychain {
    private static let service = "fr.lauriat.ZendureMonitor"
    static let collectorTokenAccount = "collectorToken"

    static func read(_ account: String) -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Vrai si le jeton est bien enregistré. Lu au premier plan seulement :
    /// accessible appareil déverrouillé, sans migration vers un autre appareil.
    @discardableResult
    static func save(_ value: String, _ account: String) -> Bool {
        SecItemDelete(base(account) as CFDictionary)
        var attributes = base(account)
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
