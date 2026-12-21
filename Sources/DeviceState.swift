import Foundation
import ZendureCore

/// One physical battery pack, from the `packData` array of the report.
struct PackInfo: Identifiable, Equatable {
    var id: String { serialNumber }
    var serialNumber: String
    var socLevel: Double?      // %
    var temperature: Double?   // °C (report gives 0.1 K)
    var power: Double?         // W
    var packType: Int?         // code modèle (voir BatteryPack)

    /// `maxTemp` arrives in tenths of kelvin (e.g. 3081 → 35 °C).
    static func celsius(fromTenthsKelvin raw: Double) -> Double {
        raw / 10.0 - 273.15
    }
}

/// Snapshot of the SolarFlow device, parsed from `GET /properties/report` (zenSDK local API).
struct DeviceState {
    var solarInputPower: Double = 0      // W — total PV input
    var solarChannels: [Double] = []     // W — per-MPPT (solarPower1…6)
    var electricLevel: Double?           // % — average SOC
    var outputHomePower: Double = 0      // W — output to home
    var gridInputPower: Double = 0       // W — grid input (AC charging)
    var packInputPower: Double = 0       // W — battery discharge
    var outputPackPower: Double = 0      // W — battery charge
    var offGridPower: Double = 0         // W — prise de secours hors réseau (gridOffPower)
    var serialNumber: String?
    var packs: [PackInfo] = []
    var acMode: Int?                     // 1 = charge secteur, 2 = injection
    var inputLimit: Double?              // W — plafond de charge AC
    var outputLimit: Double?             // W — plafond de sortie
    var deviceTemperature: Double?       // °C (hyperTmp, 0.1 K)
    var remainOutMinutes: Double?        // min — autonomie estimée en décharge
    var rssi: Double?                    // dBm — signal WiFi du device
    var batteryVoltage: Double?          // V (BatVolt, 0.01 V)
    var socMax: Double?                  // % — plafond de charge (socSet, 0.1 %)
    var socMin: Double?                  // % — plancher de décharge (minSoc, 0.1 %)
    /// Injection vers le réseau public (zenSDK `gridReverse`) : 0 désactivée,
    /// 1 autorisée, 2 interdite. Seul 1 laisse partir le surplus quand la
    /// batterie est pleine ; sinon la production est bridée.
    var gridReverse: Int?
    var updatedAt: Date = .now

    /// Positive = charging, negative = discharging.
    var batteryFlow: Double { outputPackPower - packInputPower }

    /// Une réserve (`minSoc`) au-dessus du niveau actuel déclenche la recharge
    /// de protection du firmware DEPUIS LE RÉSEAU, à pleine puissance
    /// (~2,4 kW par SolarFlow 2400 Pro, constaté le 2026-10-03).
    func reserveWouldChargeFromGrid(_ reserve: Double) -> Bool {
        ReserveRule.wouldChargeFromGrid(level: electricLevel, reserve: reserve)
    }

    /// Valeurs pilotables actuelles (réglage des limites, journal des écritures).
    var limitSnapshot: LimitSnapshot {
        LimitSnapshot(electricLevel: electricLevel, socMin: socMin, socMax: socMax,
                      gridReverse: gridReverse, acMode: acMode,
                      outputLimit: outputLimit, inputLimit: inputLimit)
    }

    /// Capacité totale des packs (Wh), nil si un pack n'est pas reconnu.
    var batteryCapacityWh: Double? { BatteryPack.totalCapacityWh(packTypes: packs.map(\.packType)) }

    /// Le surplus peut-il partir sur le réseau ? nil si l'appareil ne le dit pas.
    var feedInAllowed: Bool? { gridReverse.map { $0 == 1 } }

    /// Agrège plusieurs SolarFlow en une seule « installation » : puissances
    /// additionnées, packs concaténés, SOC pondéré par le nombre de packs
    /// (`packData` ne donne aucune capacité : packs supposés équivalents).
    /// Les valeurs propres à un appareil (SN, limites, voies PV, température…)
    /// n'ont pas de sens sur la somme et passent à nil — le SN surtout, pour
    /// qu'aucune commande ne puisse partir vers une batterie à partir de
    /// l'agrégat. Un seul appareil est renvoyé tel quel.
    static func combine(_ states: [DeviceState]) -> DeviceState? {
        guard let first = states.first else { return nil }
        guard states.count > 1 else { return first }

        var combined = DeviceState()
        combined.solarInputPower = states.reduce(0) { $0 + $1.solarInputPower }
        combined.outputHomePower = states.reduce(0) { $0 + $1.outputHomePower }
        combined.gridInputPower = states.reduce(0) { $0 + $1.gridInputPower }
        combined.packInputPower = states.reduce(0) { $0 + $1.packInputPower }
        combined.outputPackPower = states.reduce(0) { $0 + $1.outputPackPower }
        combined.offGridPower = states.reduce(0) { $0 + $1.offGridPower }
        combined.packs = states.flatMap(\.packs)

        let weighted = states.compactMap { state in
            state.electricLevel.map { (level: $0, weight: Double(max(state.packs.count, 1))) }
        }
        let totalWeight = weighted.reduce(0) { $0 + $1.weight }
        if totalWeight > 0 {
            combined.electricLevel = weighted.reduce(0) { $0 + $1.level * $1.weight } / totalWeight
        }
        combined.updatedAt = states.map(\.updatedAt).min() ?? first.updatedAt
        return combined
    }

    /// Plafond de charge AC de l'installation (W), pour les projections
    /// seulement : la somme des appareils, nil dès que l'un d'eux ne le donne
    /// pas ou annonce 0. L'agrégat de `combine`, lui, n'en porte pas.
    static func totalInputLimit(_ states: [DeviceState]) -> Double? {
        let limits = states.compactMap(\.inputLimit).filter { $0 > 0 }
        return limits.isEmpty || limits.count < states.count ? nil : limits.reduce(0, +)
    }
}

/// Dernière lecture d'un SolarFlow de l'installation — alimente la carte
/// « Appareils » et désigne la cible d'une commande (jamais l'agrégat).
struct DeviceReading: Identifiable {
    /// Hôte configuré (local) ou deviceKey (cloud).
    let id: String
    /// Nom cloud de l'appareil, sinon son SN, sinon l'hôte.
    var name: String
    /// Hôte qui a effectivement répondu (principal ou secours) — nil en cloud.
    var host: String?
    var state: DeviceState?
    var error: Error?
}

enum ZendureParser {
    /// Parses a `/properties/report` payload. The report nests values under
    /// `properties` on current firmwares, but older ones return them flat —
    /// both shapes are accepted, and numbers may arrive as Int, Double or String.
    /// `now` stamps the reading: it decides which day its energy is counted in.
    static func parse(_ data: Data, now: Date = Date()) throws -> DeviceState {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ZendureError.badPayload
        }
        let props = (root["properties"] as? [String: Any]) ?? root

        // Le Smart CT (même API zenSDK) répond aussi sur /properties/report :
        // sans garde-fou son payload « réussissait » en DeviceState tout à
        // zéro, affiché comme une mesure réelle (vécu : deviceHost pointé sur
        // le CT après un changement d'IP DHCP). Un payload de compteur est
        // refusé avec une erreur dédiée, un payload sans aucun champ SolarFlow
        // est illisible.
        if props["total_power"] != nil || props["a_aprt_power"] != nil {
            throw ZendureError.notASolarFlow
        }
        guard signatureKeys.contains(where: { props[$0] != nil }) || root["packData"] != nil else {
            throw ZendureError.badPayload
        }

        var state = DeviceState()
        state.solarInputPower = number(props["solarInputPower"]) ?? 0
        state.electricLevel = number(props["electricLevel"]) ?? number(props["socLevel"])
        state.outputHomePower = number(props["outputHomePower"]) ?? 0
        state.gridInputPower = number(props["gridInputPower"]) ?? 0
        state.packInputPower = number(props["packInputPower"]) ?? 0
        state.outputPackPower = number(props["outputPackPower"]) ?? 0
        state.offGridPower = number(props["gridOffPower"]) ?? 0
        state.serialNumber = (root["sn"] as? String) ?? (props["sn"] as? String)
        state.solarChannels = (1...6).compactMap { number(props["solarPower\($0)"]) }
        state.acMode = number(props["acMode"]).map(Int.init)
        state.inputLimit = number(props["inputLimit"])
        state.outputLimit = number(props["outputLimit"])
        state.deviceTemperature = number(props["hyperTmp"]).map { $0 / 10.0 - 273.15 }
        // remainOutTime vaut 59940 quand l'estimation est indisponible (batterie à l'arrêt).
        state.remainOutMinutes = number(props["remainOutTime"]).flatMap { $0 >= 59940 ? nil : $0 }
        state.rssi = number(props["rssi"])
        state.batteryVoltage = number(props["BatVolt"]).map { $0 / 100.0 }
        state.socMax = number(props["socSet"]).map { $0 / 10.0 }
        state.socMin = number(props["minSoc"]).map { $0 / 10.0 }
        state.gridReverse = number(props["gridReverse"]).map(Int.init)
        if let packData = root["packData"] as? [[String: Any]] {
            state.packs = packData.compactMap { pack in
                guard let sn = pack["sn"] as? String else { return nil }
                return PackInfo(
                    serialNumber: sn,
                    socLevel: number(pack["socLevel"]),
                    temperature: number(pack["maxTemp"]).map(PackInfo.celsius(fromTenthsKelvin:)),
                    power: number(pack["power"]),
                    packType: number(pack["packType"]).map(Int.init)
                )
            }
        }
        state.updatedAt = now
        return state
    }

    /// Au moins un de ces champs doit être présent pour accepter le payload
    /// comme un SolarFlow (`sn` et `rssi` exclus : le CT les publie aussi).
    private static let signatureKeys = [
        "solarInputPower", "solarPower1", "electricLevel", "socLevel",
        "outputHomePower", "gridInputPower", "packInputPower", "outputPackPower",
        "gridOffPower", "hyperTmp", "remainOutTime", "acMode",
        "inputLimit", "outputLimit", "BatVolt", "socSet", "minSoc",
    ]

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }
}

enum ZendureError: LocalizedError {
    case badPayload
    case notASolarFlow
    case badResponse(Int)
    case noHost
    case noCloudKey
    case cloudWaiting
    case cloudStale
    case cloudUnavailable(String)
    case cloudReadOnly
    case noHomeAssistantToken
    case homeAssistantUnauthorized
    case homeAssistantStale
    case homeAssistantRedirect
    case invalidHomeAssistantURL
    case invalidHomeAssistantEntity

    var errorDescription: String? {
        switch self {
        case .badPayload: return String(localized: "Réponse du device illisible (JSON inattendu).")
        case .notASolarFlow: return String(localized: "Cette adresse répond comme un Smart CT (compteur), pas comme un SolarFlow — vérifiez l'adresse du device dans les Réglages.")
        case .badResponse(let code): return String(localized: "Le device a répondu HTTP \(code).")
        case .noHost: return String(localized: "Aucune adresse configurée — ouvrez les Réglages.")
        case .noCloudKey: return String(localized: "Aucune Cloud Key enregistrée — ouvrez les Réglages.")
        case .cloudWaiting: return String(localized: "En attente des premières données du cloud Zendure…")
        case .cloudStale: return String(localized: "Plus de données du cloud Zendure depuis 3 minutes.")
        case .cloudUnavailable(let message): return message
        case .cloudReadOnly: return String(localized: "Le contrôle n'est pas disponible en mode Cloud (lecture seule).")
        case .noHomeAssistantToken: return String(localized: "Aucun jeton Home Assistant enregistré — ouvrez les Réglages.")
        case .homeAssistantStale: return String(localized: "Home Assistant ne reçoit plus de mesure récente du Smart CT.")
        case .homeAssistantRedirect: return String(localized: "Home Assistant a répondu par une redirection — indiquez l'URL finale (le jeton n'est jamais envoyé ailleurs).")
        case .invalidHomeAssistantURL: return String(localized: "URL de Home Assistant invalide (ex. http://homeassistant.local:8123).")
        case .invalidHomeAssistantEntity: return String(localized: "Entité invalide (ex. sensor.smart_ct_reseau).")
        case .homeAssistantUnauthorized: return String(localized: "Home Assistant a refusé le jeton (HTTP 401) — créez un jeton longue durée dans votre profil HA.")
        }
    }
}
