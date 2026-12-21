import Foundation

/// Répartition de la production solaire à partir des flux instantanés du hub.
/// Bilan : solaire + réseau + décharge = maison + charge + hors-réseau (+ pertes).
/// Le hub ne mesure pas la consommation de la maison — on ne peut donc pas
/// calculer un vrai taux d'autoconsommation, mais la part de la production
/// stockée vs envoyée directement est déductible des flux.
public enum EnergyMath {
    /// Puissance de charge batterie couverte par le solaire : la charge AC
    /// (heures creuses) est alimentée par le réseau en premier, le reste
    /// vient du solaire, borné par la production.
    public static func solarToBattery(solar: Double, charge: Double, gridIn: Double) -> Double {
        max(0, min(solar, charge - gridIn))
    }

    /// Part stockée de la production du jour (0…1) — nil tant que la
    /// production est trop faible pour que le ratio ait un sens.
    public static func storedShare(storedWh: Double, solarWh: Double) -> Double? {
        guard solarWh >= 1 else { return nil }
        return min(storedWh / solarWh, 1)
    }

    /// Soutirage réseau de la maison seule : la mesure du Smart CT inclut la
    /// charge secteur du SolarFlow — on la déduit.
    public static func gridToHome(ctTotal: Double, gridIn: Double) -> Double {
        max(0, ctTotal - gridIn)
    }

    /// Consommation totale de la maison : sortie SolarFlow + bilan du Smart CT
    /// (hors charge secteur). En injection, le CT est négatif : la part de la
    /// sortie qui part au réseau n'est pas consommée par la maison.
    public static func homeTotal(ctTotal: Double, gridIn: Double, outputHome: Double) -> Double {
        max(0, outputHome + ctTotal - gridIn)
    }

    /// Part de la sortie SolarFlow consommée par la maison ; le reste
    /// (`outputHome` moins cette part) repart au réseau. Ruban et libellé
    /// Maison restent ainsi égaux dans les schémas de flux.
    public static func outputToHome(ctTotal: Double, gridIn: Double, outputHome: Double) -> Double {
        min(outputHome, homeTotal(ctTotal: ctTotal, gridIn: gridIn, outputHome: outputHome))
    }

    /// Autosuffisance : part (0…1) de la consommation couverte sans le réseau,
    /// même définition que `EnergyForecast.Balance` — nil sans consommation.
    public static func selfSufficiency(homeWh: Double, gridWh: Double) -> Double? {
        homeWh > 0 ? min(max(1 - gridWh / homeWh, 0), 1) : nil
    }

    /// Seuil de soutirage réseau (W) en dessous duquel la maison est
    /// considérée en autoconsommation : absorbe le bruit de mesure du Smart CT
    /// et les quelques watts que la régulation zéro-injection laisse passer.
    public static let gridDrawThreshold: Double = 50

    /// Vrai quand la maison (hors charge secteur du SolarFlow) tire du réseau
    /// au-delà du seuil ; faux quand elle est en autoconsommation.
    public static func isDrawingFromGrid(ctTotal: Double, gridIn: Double) -> Bool {
        gridToHome(ctTotal: ctTotal, gridIn: gridIn) > gridDrawThreshold
    }

    /// Facteur d'atténuation nuageuse de Kasten–Czeplak (1980) :
    /// G = G_clair × (1 − 0,75 × (C/8)^3,4), C en octas — ici la couverture
    /// arrive en % (0–100). Plancher naturel : 0,25 à ciel entièrement couvert.
    public static func cloudFactor(coverPercent: Double) -> Double {
        let cover = min(max(coverPercent / 100, 0), 1)
        return 1 - 0.75 * pow(cover, 3.4)
    }
}
