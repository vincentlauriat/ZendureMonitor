import Foundation

/// Client de l'API PRIVÉE de l'app mobile Zendure — la seule voie connue vers
/// l'historique d'énergie (endpoints tdengine). Totalement isolée du chemin
/// Cloud Key (`ZendureAPI`) : auth différente (email/mot de passe → jeton
/// Blade-Auth), base différente (`serverNodeUrl` renvoyé par le login).
///
/// Protocole relevé dans le module FHEM RP-Develop/Zendure et
/// solarflow-statuspage — API non contractuelle. Les constructeurs de
/// requêtes sont `static` et purs pour être testables sans réseau.
/// Module porté depuis l'app exploratoire ZendureCloud. Partagé par le Mac et
/// l'iPhone : les erreurs sont typées, chaque app en écrit le texte.
public enum ZendureAppAPI {
    public struct Session: Equatable, Sendable {
        public let accessToken: String
        public let serverNodeUrl: URL

        public init(accessToken: String, serverNodeUrl: URL) {
            self.accessToken = accessToken
            self.serverNodeUrl = serverNodeUrl
        }
    }

    /// Appareil tel que renvoyé par `queryDeviceListByConsumerId` — son `id`
    /// (distinct du deviceKey !) est la clé des appels d'historique.
    public struct AppDevice: Equatable, Identifiable, Sendable {
        public let id: String
        public let idIsNumeric: Bool
        public let snNumber: String?
        public let name: String?
        /// Modèle donné par Zendure, contrairement à `name` que l'utilisateur choisit.
        public let model: String?

        public init(id: String, idIsNumeric: Bool, snNumber: String?, name: String?, model: String? = nil) {
            self.id = id
            self.idIsNumeric = idIsNumeric
            self.snNumber = snNumber
            self.name = name
            self.model = model
        }

        public var displayName: String {
            if let name, !name.isEmpty { return name }
            if let snNumber, !snNumber.isEmpty { return snNumber }
            return id
        }
    }

    public enum APIError: Error, Equatable {
        case unreadable
        /// Jeton ou identifiants refusés : HTTP 200 avec un `code` 401.
        case unauthorized(String)
        /// Requête refusée : message du serveur, ou code à défaut.
        case refused(String)
        case incompleteLogin
        /// Serveur de données absent du domaine de Zendure : le jeton n'y part pas.
        case untrustedNode(String)
        case missingDevices
        case missingEnergy
        case missingDetail

        public var isUnauthorized: Bool {
            if case .unauthorized = self { return true }
            return false
        }
    }

    private static let secretKeys: Set<String> = ["password", "accesstoken", "refreshtoken", "iotpassword", "oauthid"]

    /// Corps de requête ou de réponse affichable : les champs sensibles sont
    /// remplacés par « ••• », à toute profondeur. Un corps sans secret est rendu
    /// tel quel ; un corps qui n'est pas du JSON aussi, tronqué.
    public static func redactedBody(_ body: Data?) -> String {
        guard let body else { return "" }
        guard let object = try? JSONSerialization.jsonObject(with: body) else {
            return String(decoding: body.prefix(500), as: UTF8.self)
        }
        var found = false
        func redact(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(redact) }
            guard let fields = value as? [String: Any] else { return value }
            return Dictionary(uniqueKeysWithValues: fields.map { key, value -> (String, Any) in
                guard secretKeys.contains(key.lowercased()) else { return (key, redact(value)) }
                found = true
                return (key, "•••")
            })
        }
        let redacted = redact(object)
        guard found else { return String(decoding: body, as: UTF8.self) }
        guard let data = try? JSONSerialization.data(withJSONObject: redacted, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public static let defaultBase = URL(string: "https://app.zendure.tech/eu")!

    /// Seuls serveurs à qui confier identifiants et jeton.
    public static func isTrusted(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return host == "zendure.tech" || host.hasSuffix(".zendure.tech")
    }

    /// En-têtes imitant l'app iOS (relevés dans FHEM/solarflow-statuspage).
    /// Avant login : Authorization Basic constante ; après : Blade-Auth.
    public static func headers(accessToken: String?) -> [String: String] {
        var headers = [
            "Content-Type": "application/json",
            "Accept": "*/*",
            "Accept-Language": "fr-FR",
            "appVersion": "4.3.1",
            "User-Agent": "Zendure/4.3.1 (iPhone; iOS 14.4.2; Scale/3.00)",
        ]
        if let accessToken {
            headers["Blade-Auth"] = "bearer \(accessToken)"
        } else {
            // Avant login, l'app envoie ce couple exact (relevé dans
            // solarflow-statuspage) — y compris le « bearer (null) ».
            headers["Authorization"] = "Basic Q29uc3VtZXJBcHA6NX4qUmRuTnJATWg0WjEyMw=="
            headers["Blade-Auth"] = "bearer (null)"
        }
        return headers
    }

    // MARK: - Login

    public static func loginRequest(base: URL, account: String, password: String) -> URLRequest {
        var request = URLRequest(url: base.appending(path: "auth/app/token"))
        request.httpMethod = "POST"
        for (key, value) in headers(accessToken: nil) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let body: [String: Any] = [
            "password": password,
            "account": account,
            "appId": "121c83f761305d6cf7e",
            "appType": "iOS",
            "grantType": "password",
            "tenantId": "",
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func parseLogin(_ data: Data) throws -> Session {
        let root = try rootObject(data)
        guard let payload = root["data"] as? [String: Any],
              let token = payload["accessToken"] as? String, !token.isEmpty,
              let nodeRaw = payload["serverNodeUrl"] as? String, !nodeRaw.isEmpty
        else {
            throw APIError.incompleteLogin
        }
        let normalized = nodeRaw.hasPrefix("http") ? nodeRaw : "https://\(nodeRaw)"
        guard let node = URL(string: normalized), isTrusted(node) else {
            throw APIError.untrustedNode(nodeRaw)
        }
        return Session(accessToken: token, serverNodeUrl: node)
    }

    // MARK: - Liste des appareils côté app (pour obtenir les `id`)

    public static func appDeviceListRequest(base: URL, session: Session) -> URLRequest {
        var request = URLRequest(url: base.appending(path: "productModule/device/queryDeviceListByConsumerId"))
        request.httpMethod = "POST"
        for (key, value) in headers(accessToken: session.accessToken) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = Data("{}".utf8)
        return request
    }

    public static func parseAppDevices(_ data: Data) throws -> [AppDevice] {
        let root = try rootObject(data)
        guard let list = root["data"] as? [[String: Any]] else {
            throw APIError.missingDevices
        }
        return list.compactMap { entry in
            guard let rawId = entry["id"] else { return nil }
            let isNumeric = rawId is Int || rawId is NSNumber
            return AppDevice(
                id: describe(rawId),
                idIsNumeric: isNumeric,
                snNumber: entry["snNumber"] as? String,
                name: entry["name"] as? String ?? entry["deviceName"] as? String,
                model: entry["modelName"] as? String ?? entry["productName"] as? String
            )
        }
    }

    // MARK: - Historique tdengine

    /// `date == nil` → totaux vie entière (`type` chaîne vide, dates vides),
    /// sinon totaux du jour donné (`type` 1, beginDate = endDate = date).
    /// `minutes` ajoute les puissances minute par minute (`type` 0) : mêmes
    /// totaux, mais 0,7 Mo au lieu de 2 Ko.
    public static func energyRequest(session: Session, device: AppDevice, date: String?, minutes: Bool = false,
                              endpoint: String = "energy",
                              zone: String = TimeZone.current.identifier) -> URLRequest {
        request(session: session, path: "tdengine/device/solarFlow/\(endpoint)", body: [
            "aceId": "",
            "deviceId": deviceValue(device),
            "beginDate": date ?? "",
            "endDate": date ?? "",
            "zone": zone,
            "type": date == nil ? "" : (minutes ? 0 : 1),
        ])
    }

    /// `POST` authentifié vers le serveur de données du compte.
    static func request(session: Session, path: String, body: [String: Any]) -> URLRequest {
        var request = URLRequest(url: session.serverNodeUrl.appending(path: path))
        request.httpMethod = "POST"
        for (key, value) in headers(accessToken: session.accessToken) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Identifiant renvoyé dans la forme reçue, nombre ou chaîne.
    static func deviceValue(_ device: AppDevice) -> Any {
        if device.idIsNumeric, let numeric = Int(device.id) { return numeric }
        return device.id
    }

    /// Extrait les champs numériques de `data` (les tableaux `energyVos` et
    /// `data` — séries des graphiques — sont ignorés à ce stade).
    public static func parseEnergyFields(_ data: Data) throws -> [String: Double] {
        energyFields(try energyPayload(data))
    }

    static func energyPayload(_ data: Data) throws -> [String: Any] {
        guard let payload = try rootObject(data)["data"] as? [String: Any] else { throw APIError.missingEnergy }
        return payload
    }

    static func energyFields(_ payload: [String: Any]) -> [String: Double] {
        var fields: [String: Double] = [:]
        for (key, value) in payload where !(value is [Any]) && !(value is [String: Any]) {
            if let number = number(value) {
                fields[key] = number
            }
        }
        return fields
    }

    /// Clés méta renvoyées même par un appareil sans historique — le
    /// SmartMeter 3CT reçoit de tdengine la structure solarFlow complète,
    /// toutes valeurs à 0.
    public static let energyMetaKeys: Set<String> = ["type", "productType"]

    /// Vrai si les champs portent un signal réel : au moins une valeur non
    /// nulle hors clés méta. Des champs présents mais tous à zéro (SmartMeter
    /// 3CT) ne comptent pas comme de l'historique.
    public static func hasEnergySignal(_ fields: [String: Double]) -> Bool {
        fields.contains { !energyMetaKeys.contains($0.key) && $0.value != 0 }
    }

    // MARK: - Helpers

    /// Nombre JSON, toléré en chaîne ; nil s'il n'est pas fini ou s'il est hors de
    /// toute grandeur réelle (il finirait dans une conversion en entier).
    public static func number(_ value: Any?) -> Double? {
        let number: Double? = switch value {
        case let n as NSNumber: n.doubleValue
        case let s as String: Double(s)
        default: nil
        }
        return number.flatMap { $0.isFinite && abs($0) < 1e12 ? $0 : nil }
    }

    /// `id` d'appareil re-présentable en String, qu'il arrive en nombre ou en
    /// chaîne dans le JSON (les deux formes ont été observées).
    public static func describe(_ value: Any) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return String(describing: value)
    }

    /// Lève l'erreur que porte une réponse, sans en lire le contenu.
    public static func checkEnvelope(_ data: Data) throws { _ = try rootObject(data) }

    static func rootObject(_ data: Data) throws -> [String: Any] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw APIError.unreadable
        }
        let success = root["success"] as? Bool ?? false
        let code = (root["code"] as? Int) ?? (root["code"] as? NSNumber)?.intValue ?? 0
        guard success || code == 200 else {
            let message = root["msg"] as? String ?? "code \(code)"
            throw code == 401 ? APIError.unauthorized(message) : APIError.refused(message)
        }
        return root
    }

    /// Les `count` derniers jours (aujourd'hui inclus), du plus ancien au plus
    /// récent, au format yyyy-MM-dd.
    public static func dateStrings(back count: Int, from reference: Date = Date(),
                            calendar: Calendar = .current) -> [String] {
        guard count > 0 else { return [] }
        return (0..<count).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: reference) else { return nil }
            return DayKey.string(from: day)
        }
    }
}
