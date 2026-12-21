import Foundation

/// Ce qui ne dépend pas du scénario, hors horizon.
public struct ProjectionInputs: Equatable {
    public let start: Date
    public let horizonHours: Int
    public let hasSite: Bool
    public let hasPanelArrays: Bool
    public let weatherError: String?
    /// Courbes solaires par ciel, au quart d'heure depuis `start`.
    public let solar: [ScenarioSettings.Sky: [SolarForecast.Point]]
    public let loadProfile: [Double?]
    /// Talon et consommation journalière mesurés, tirés du profil.
    public let loadShape: EnergyForecast.LoadShape?
    public let hasConsumption: Bool
    public let calibration: EnergyForecast.Calibration?
    public let calibrated: Bool
    /// Valeurs actuelles de la batterie, nil si l'appareil ne les a pas encore données.
    public let current: CurrentBattery?

    public init(start: Date, horizonHours: Int, hasSite: Bool, hasPanelArrays: Bool, weatherError: String?,
                solar: [ScenarioSettings.Sky: [SolarForecast.Point]], loadProfile: [Double?],
                loadShape: EnergyForecast.LoadShape?, hasConsumption: Bool,
                calibration: EnergyForecast.Calibration?, calibrated: Bool, current: CurrentBattery?) {
        self.start = start
        self.horizonHours = horizonHours
        self.hasSite = hasSite
        self.hasPanelArrays = hasPanelArrays
        self.weatherError = weatherError
        self.solar = solar
        self.loadProfile = loadProfile
        self.loadShape = loadShape
        self.hasConsumption = hasConsumption
        self.calibration = calibration
        self.calibrated = calibrated
        self.current = current
    }

    public var end: Date { start.addingTimeInterval(TimeInterval(horizonHours) * 3600) }
}

/// Valeurs actuelles de la batterie. Seul le niveau est indispensable :
/// une réserve ou un plafond que l'appareil ne donne pas (`minSoc`,
/// `socSet` absents) prend une valeur supposée, signalée et réglable.
public struct CurrentBattery: Equatable {
    public static let assumedFloor = 10.0
    public static let assumedCeiling = 100.0

    public let level: Double
    public let knownFloor: Double?
    public let knownCeiling: Double?
    /// Nil quand l'appareil ne la donne pas ou qu'elle vaut 0 (mode piloté).
    public let outputLimit: Double?
    /// Plafond de charge AC (charge depuis le réseau), nil quand l'appareil
    /// ne le donne pas ou qu'il vaut 0.
    public let inputLimit: Double?

    public init(level: Double, knownFloor: Double?, knownCeiling: Double?, outputLimit: Double?,
                inputLimit: Double? = nil) {
        self.level = level
        self.knownFloor = knownFloor
        self.knownCeiling = knownCeiling
        self.outputLimit = outputLimit
        self.inputLimit = inputLimit
    }

    public var floor: Double { knownFloor ?? Self.assumedFloor }
    public var ceiling: Double { knownCeiling ?? Self.assumedCeiling }
}
