import Foundation

/// D'où vient l'électricité de la maison en ce moment : ce que l'icône de la
/// barre de menu affiche quand un Smart CT mesure le réseau.
public enum HomeSupply: Equatable, Sendable {
    /// Le solaire couvre la maison et il en reste : la batterie se charge ou
    /// le surplus part sur le réseau.
    case surplus
    /// Autoconsommation, mais la batterie se vide pour couvrir la maison.
    case battery
    /// La maison tire du réseau au-delà du seuil de soutirage.
    case grid

    /// Décharge (W) en dessous de laquelle la batterie est considérée au
    /// repos : absorbe les quelques watts de régulation du SolarFlow.
    public static let dischargeThreshold: Double = 20

    /// `ctTotal` : Smart CT (W, positif en soutirage) ; `gridIn` : charge
    /// secteur du SolarFlow ; `batteryDischarge` : décharge des packs (W).
    public init(ctTotal: Double, gridIn: Double, batteryDischarge: Double) {
        if EnergyMath.isDrawingFromGrid(ctTotal: ctTotal, gridIn: gridIn) {
            self = .grid
        } else if batteryDischarge > Self.dischargeThreshold {
            self = .battery
        } else {
            self = .surplus
        }
    }
}
