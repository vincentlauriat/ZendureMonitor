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

    /// Âge maximal d'une mesure HA (`last_reported`) : au-delà, la valeur est
    /// figée (compteur perdu côté HA) et n'est pas présentée comme un flux réel.
    static let maxAge: TimeInterval = 180

    /// URL de base normalisée : espaces et `/` finaux retirés, `http://` ajouté
    /// sans schéma. nil si ce n'est pas une URL http(s) avec un hôte.
    static func normalizedBaseURL(_ raw: String) -> String? {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.contains("://") { base = "http://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return base
    }

    /// Identifiant d'entité normalisé (minuscules) ou nil s'il est invalide.
    static func normalizedEntity(_ raw: String) -> String? {
        let entity = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entity.range(of: #"^[a-z0-9_]+\.[a-z0-9_]+$"#, options: .regularExpression) != nil ? entity : nil
    }

    /// Requête authentifiée, nil si l'URL, l'entité ou le jeton sont inutilisables.
    static func request(baseURL: String, entity: String, token: String) -> URLRequest? {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty,
              let base = normalizedBaseURL(baseURL),
              let entity = normalizedEntity(entity),
              let url = URL(string: "\(base)/api/states/\(entity)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Décode l'état HA : `{"state": "-12", "attributes": {"unit_of_measurement": "W"},
    /// "last_reported": "…"}`. `unavailable`/`unknown`, une valeur non numérique ou
    /// une mesure plus vieille que `maxAge` → erreur (jamais de 0 ni de valeur figée).
    /// L'horodatage retenu est celui de HA (`last_reported`, sinon `last_updated`).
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
        var updatedAt = date
        if let stamp = (root["last_reported"] as? String) ?? (root["last_updated"] as? String) {
            guard let reported = parseTimestamp(stamp) else { throw ZendureError.badPayload }
            if date.timeIntervalSince(reported) > maxAge { throw ZendureError.homeAssistantStale }
            updatedAt = min(reported, date)
        }
        return CTReport(totalPower: watts, phases: [], deviceId: nil, updatedAt: updatedAt)
    }

    /// Horodatage HA : ISO 8601 avec ou sans fraction (`2026-12-16T16:20:34.123456+00:00`).
    static func parseTimestamp(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // Fraction de plus de 3 chiffres (microsecondes HA) : on la tronque.
        if let range = text.range(of: #"\.\d+"#, options: .regularExpression) {
            let digits = text[range].dropFirst().prefix(3)
            return withFraction.date(from: text.replacingCharacters(in: range, with: "." + digits))
        }
        return nil
    }
}
