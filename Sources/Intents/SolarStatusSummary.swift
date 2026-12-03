import Foundation
import ZendureCore

/// Phrase rendue par l'intent « État de l'installation solaire » (Raccourcis,
/// Siri, Spotlight) : production, batterie, maison, réseau. Logique pure,
/// testée sans l'app : l'intent ne fait que lire le `Monitor`.
enum SolarStatusSummary: Equatable {
    /// Le SolarFlow ne répond plus (alerte hors ligne du Monitor).
    case offline
    /// Pas encore de mesure (app tout juste lancée, première lecture en cours).
    case waiting
    /// Les lectures échouent : aucune mesure, ou la dernière a plus d'une
    /// minute (on ne lit pas des watts périmés comme s'ils étaient actuels).
    case unreachable
    case reading(Reading)

    struct Reading: Equatable {
        var solarW: Double
        /// nil quand la batterie ne remonte pas sa charge.
        var batteryPercent: Double?
        var homeW: Double
        var grid: GridState
    }

    /// État du réseau, avec la même lecture que l'écran Maintenant (signe du
    /// Smart CT) et l'icône de la barre de menu (seuil de soutirage).
    enum GridState: Equatable {
        /// Pas de Smart CT, ou il ne répond pas : on ne devine pas.
        case notMeasured
        case importing(watts: Double)
        case exporting(watts: Double)
        /// Soutirage sous le seuil : la maison vit sur son solaire et sa batterie.
        case selfSupplied

        /// `ctTotal` : mesure du Smart CT (W, positive en soutirage, négative
        /// en injection), nil sans compteur. `gridIn` : charge secteur du
        /// SolarFlow, déduite pour juger du soutirage de la maison seule.
        init(ctTotal: Double?, gridIn: Double) {
            guard let ctTotal else { self = .notMeasured; return }
            if ctTotal < 0 {
                self = .exporting(watts: -ctTotal)
            } else if EnergyMath.isDrawingFromGrid(ctTotal: ctTotal, gridIn: gridIn) {
                self = .importing(watts: ctTotal)
            } else {
                self = .selfSupplied
            }
        }
    }

    /// Une phrase complète, à lire ou à afficher.
    var text: String {
        switch self {
        case .offline:
            return String(localized: "Zendure Monitor : installation hors ligne")
        case .waiting:
            return String(localized: "Zendure Monitor : pas encore de données. Réessayez dans quelques secondes.")
        case .unreachable:
            return String(localized: "Zendure Monitor : le SolarFlow ne répond pas. Vérifiez qu'il est allumé et joignable.")
        case .reading(let reading):
            return Self.sentence(reading)
        }
    }

    private static func sentence(_ r: Reading) -> String {
        var parts = [String(localized: "solaire \(Format.watts(r.solarW))")]
        if let soc = r.batteryPercent {
            // Tronqué comme dans la barre de menu et la scène : mêmes chiffres partout.
            parts.append(String(localized: "batterie \(Int(soc)) %"))
        }
        parts.append(String(localized: "maison \(Format.watts(r.homeW))"))
        switch r.grid {
        case .notMeasured:
            parts.append(String(localized: "réseau non mesuré"))
        case .importing(let watts):
            parts.append(String(localized: "soutirage réseau \(Format.watts(watts))"))
        case .exporting(let watts):
            parts.append(String(localized: "injection réseau \(Format.watts(watts))"))
        case .selfSupplied:
            parts.append(String(localized: "la maison vit sur son solaire et sa batterie"))
        }
        return String(localized: "Zendure Monitor : \(parts.joined(separator: ", "))")
    }
}
