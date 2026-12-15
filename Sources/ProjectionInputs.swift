import Foundation
import ZendureCore

/// Ce qui ne dépend pas du scénario, hors horizon.
struct ProjectionInputs: Equatable {
    let start: Date
    let horizonHours: Int
    let hasSite: Bool
    let hasPanelArrays: Bool
    let weatherError: String?
    /// Courbes solaires par ciel, au quart d'heure depuis `start`.
    let solar: [ScenarioSettings.Sky: [SolarForecast.Point]]
    let loadProfile: [Double?]
    /// Talon et consommation journalière mesurés, tirés du profil.
    let loadShape: EnergyForecast.LoadShape?
    let hasConsumption: Bool
    let calibration: EnergyForecast.Calibration?
    let calibrated: Bool
    /// Valeurs actuelles de la batterie, nil si l'appareil ne les a pas encore données.
    let current: CurrentBattery?

    var end: Date { start.addingTimeInterval(TimeInterval(horizonHours) * 3600) }
}

/// Valeurs actuelles de la batterie. Seul le niveau est indispensable :
/// une réserve ou un plafond que l'appareil ne donne pas (`minSoc`,
/// `socSet` absents) prend une valeur supposée, signalée et réglable.
struct CurrentBattery: Equatable {
    static let assumedFloor = 10.0
    static let assumedCeiling = 100.0

    let level: Double
    let knownFloor: Double?
    let knownCeiling: Double?
    /// Nil quand l'appareil ne la donne pas ou qu'elle vaut 0 (mode piloté).
    let outputLimit: Double?
    /// Plafond de charge AC (charge depuis le réseau), nil quand l'appareil
    /// ne le donne pas ou qu'il vaut 0.
    var inputLimit: Double? = nil

    var floor: Double { knownFloor ?? Self.assumedFloor }
    var ceiling: Double { knownCeiling ?? Self.assumedCeiling }
}
