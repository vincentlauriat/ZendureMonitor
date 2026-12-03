import Foundation

/// Seuils de niveau de charge (SOC) communs à toute l'app — panneau, tableau
/// de bord, schémas de flux et widget lisent la même gravité : faible à
/// 15 % et moins, à surveiller sous 40 %.
public enum BatteryLevel {
    public enum Severity: Equatable {
        case low
        case warning
        case normal
    }

    /// Faible : SOC inférieur ou égal à ce seuil.
    public static let lowThreshold = 15.0
    /// À surveiller : SOC strictement inférieur à ce seuil.
    public static let warningThreshold = 40.0

    public static func severity(_ soc: Double) -> Severity {
        if soc <= lowThreshold { return .low }
        if soc < warningThreshold { return .warning }
        return .normal
    }
}
