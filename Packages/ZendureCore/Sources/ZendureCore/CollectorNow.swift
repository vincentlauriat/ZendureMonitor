import Foundation

/// Réponse de `GET /now` du collecteur 24/7 (Scripts/collector) : le dernier
/// échantillon complet de l'installation, gardé en mémoire par le collecteur.
/// Puissances en W, `battery` signée (décharge > 0), `ct` signé (injection < 0),
/// `soc`, `gridToHome` et `ct` absents sans mesure.
public struct CollectorNow: Codable, Equatable, Sendable {
    public struct Device: Codable, Equatable, Sendable {
        public var solar: Double
        public var outputHome: Double
        public var gridIn: Double
        public var packIn: Double
        public var packOut: Double
        public var soc: Double?
        public var packs: Int
        /// Réglages de la batterie (projections) : réserve et plafond en %,
        /// limite de sortie en W. Absents d'un collecteur plus ancien.
        public var socMin: Double?
        public var socMax: Double?
        public var outputLimit: Double?
        /// Type de chaque pack (capacité, `BatteryPack`) ; vide d'un collecteur plus ancien.
        public var packTypes: [Int?]

        public init(solar: Double, outputHome: Double, gridIn: Double, packIn: Double,
                    packOut: Double, soc: Double?, packs: Int, socMin: Double? = nil,
                    socMax: Double? = nil, outputLimit: Double? = nil, packTypes: [Int?] = []) {
            self.solar = solar
            self.outputHome = outputHome
            self.gridIn = gridIn
            self.packIn = packIn
            self.packOut = packOut
            self.soc = soc
            self.packs = packs
            self.socMin = socMin
            self.socMax = socMax
            self.outputLimit = outputLimit
            self.packTypes = packTypes
        }

        private enum CodingKeys: String, CodingKey {
            case solar, outputHome, gridIn, packIn, packOut, soc, packs, socMin, socMax, outputLimit, packTypes
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            solar = try container.decode(Double.self, forKey: .solar)
            outputHome = try container.decode(Double.self, forKey: .outputHome)
            gridIn = try container.decode(Double.self, forKey: .gridIn)
            packIn = try container.decode(Double.self, forKey: .packIn)
            packOut = try container.decode(Double.self, forKey: .packOut)
            soc = try container.decodeIfPresent(Double.self, forKey: .soc)
            packs = try container.decode(Int.self, forKey: .packs)
            socMin = try container.decodeIfPresent(Double.self, forKey: .socMin)
            socMax = try container.decodeIfPresent(Double.self, forKey: .socMax)
            outputLimit = try container.decodeIfPresent(Double.self, forKey: .outputLimit)
            packTypes = try container.decodeIfPresent([Int?].self, forKey: .packTypes) ?? []
        }
    }

    /// Horodatage Unix de l'échantillon, et son âge (s) au moment de la réponse.
    public var ts: Int
    public var age: Int
    public var solar: Double
    public var home: Double
    public var battery: Double
    public var soc: Double?
    public var gridToHome: Double?
    public var ct: Double?
    public var outputHome: Double
    public var gridIn: Double
    public var packs: Int
    public var devices: [Device]
    /// Dernière erreur de relevé du collecteur (l'échantillon peut être ancien).
    public var lastError: String?

    public init(ts: Int, age: Int, solar: Double, home: Double, battery: Double, soc: Double?,
                gridToHome: Double?, ct: Double?, outputHome: Double, gridIn: Double, packs: Int,
                devices: [Device], lastError: String?) {
        self.ts = ts
        self.age = age
        self.solar = solar
        self.home = home
        self.battery = battery
        self.soc = soc
        self.gridToHome = gridToHome
        self.ct = ct
        self.outputHome = outputHome
        self.gridIn = gridIn
        self.packs = packs
        self.devices = devices
        self.lastError = lastError
    }

    /// Puissance renvoyée au réseau : la part de la sortie SolarFlow que la
    /// maison ne consomme pas (`EnergyMath.outputToHome`). Nil sans Smart CT.
    public var exportToGrid: Double? {
        guard let ct else { return nil }
        return outputHome - EnergyMath.outputToHome(ctTotal: ct, gridIn: gridIn, outputHome: outputHome)
    }
}
