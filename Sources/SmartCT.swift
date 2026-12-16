import Foundation

/// Mesure du compteur Zendure Smart CT (SmartMeter3CT), lue sur son API
/// locale zenSDK : `GET http://<hôte>/properties/report` renvoie un payload
/// à plat — puissance apparente par phase et total au point de comptage :
/// `{"a_aprt_power": 0, "b_aprt_power": 0, "c_aprt_power": 2089,
///   "total_power": 2089, "deviceId": "…", …}`.
///
/// `totalPower` est ce que la maison soutire du réseau public (le compteur
/// voit passer la charge secteur du SolarFlow aussi — l'appelant la déduit
/// s'il veut le soutirage « maison seule »).
struct CTReport: Equatable {
    var totalPower: Double
    /// Puissances par phase (A, B, C), en W — absentes si le firmware ne les
    /// publie pas.
    var phases: [Double]
    var deviceId: String?
    var updatedAt: Date = .now
}

enum SmartCTParser {
    static func parse(_ data: Data, at date: Date = .now) throws -> CTReport {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ZendureError.badPayload
        }
        let props = (root["properties"] as? [String: Any]) ?? root
        func num(_ key: String) -> Double? {
            switch props[key] {
            case let d as Double: return d
            case let i as Int: return Double(i)
            case let n as NSNumber: return n.doubleValue
            case let s as String: return Double(s)
            default: return nil
            }
        }
        let phases = ["a_aprt_power", "b_aprt_power", "c_aprt_power"].compactMap(num)
        guard let total = num("total_power") ?? (phases.isEmpty ? nil : phases.reduce(0, +)) else {
            throw ZendureError.badPayload
        }
        return CTReport(totalPower: total,
                        phases: phases,
                        deviceId: props["deviceId"] as? String,
                        updatedAt: date)
    }
}

/// Où lire le Smart CT. Le compteur ne sert qu'UN client HTTP à la fois :
/// quand Home Assistant l'interroge déjà, l'app le lit via l'API de HA
/// plutôt que de se battre pour l'unique connexion.
enum SmartCTSource: String, CaseIterable, Identifiable {
    /// API locale zenSDK du compteur (`/properties/report`).
    case direct
    /// État d'une entité Home Assistant qui relaie `total_power`.
    case homeAssistant

    var id: String { rawValue }
}

/// Lecture du Smart CT via l'API REST de Home Assistant :
/// `GET <base>/api/states/<entité>` avec un jeton d'accès longue durée.
enum HomeAssistantCT {
    /// Entité proposée par défaut (capteur REST `total_power`, W, positif en soutirage).
    static let defaultEntity = "sensor.smart_ct_reseau"

    /// Requête authentifiée, nil si l'URL ou l'entité sont inutilisables.
    static func request(baseURL: String, entity: String, token: String) -> URLRequest? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let entity = entity.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, !token.isEmpty,
              entity.range(of: #"^[a-z0-9_]+\.[a-z0-9_]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "\(base)/api/states/\(entity)"),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Décode l'état HA : `{"state": "-12", "attributes": {"unit_of_measurement": "W"}}`.
    /// `unavailable`/`unknown` ou une valeur non numérique → erreur (jamais de 0 inventé).
    static func parse(_ data: Data, at date: Date = .now) throws -> CTReport {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = root["state"] as? String,
              let value = Double(state.trimmingCharacters(in: .whitespaces)),
              value.isFinite else {
            throw ZendureError.badPayload
        }
        let unit = ((root["attributes"] as? [String: Any])?["unit_of_measurement"] as? String)?
            .trimmingCharacters(in: .whitespaces).lowercased()
        let watts: Double
        switch unit {
        case "kw": watts = value * 1000
        case "w", nil: watts = value
        default: throw ZendureError.badPayload
        }
        return CTReport(totalPower: watts, phases: [], deviceId: nil, updatedAt: date)
    }
}
