import Foundation
import ZendureCore

/// Textes des erreurs du client partagé.
extension ZendureAppAPI.APIError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "Réponse illisible (JSON attendu).")
        case .refused(let message), .unauthorized(let message): String(localized: "L'API Zendure a refusé la requête : \(message)")
        case .incompleteLogin: String(localized: "Réponse de login sans accessToken/serverNodeUrl.")
        case .untrustedNode(let node): String(localized: "serverNodeUrl invalide : \(node)")
        case .missingDevices: String(localized: "Réponse deviceList sans tableau data.")
        case .missingEnergy, .missingDetail: String(localized: "Réponse énergie sans objet data.")
        }
    }
}

extension ZendureAppAPI {
    /// Un échange HTTP avec l'API app, pour la section Débogage de la fenêtre
    /// Historique — le mot de passe est masqué avant enregistrement.
    struct Exchange: Identifiable, Equatable {
        let id: Int
        let date: Date
        let label: String
        let method: String
        let url: String
        /// 0 = pas de réponse (erreur transport).
        let status: Int
        let requestBody: String
        let responseBody: String
    }
}
