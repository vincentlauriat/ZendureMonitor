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

    /// Puissance renvoyée au réseau : la part de la sortie SolarFlow que la
    /// maison ne consomme pas (`EnergyMath.outputToHome`). Nil sans Smart CT.
    public var exportToGrid: Double? {
        guard let ct else { return nil }
        return outputHome - EnergyMath.outputToHome(ctTotal: ct, gridIn: gridIn, outputHome: outputHome)
    }
}
