import Foundation
import ZendureCore

/// Résumé parlé des flux en direct, partagé par le schéma nodal et le Sankey :
/// VoiceOver lit la même phrase quelle que soit la représentation choisie.
enum FlowAccessibility {
    static func summary(state: DeviceState, ctTotalPower: Double?) -> String {
        var parts: [String] = []
        parts.append(String(localized: "Panneaux \(Format.watts(state.solarInputPower))"))
        if let ct = ctTotalPower {
            let home = EnergyMath.homeTotal(ctTotal: ct, gridIn: state.gridInputPower,
                                            outputHome: state.outputHomePower)
            parts.append(String(localized: "Consommation totale de la maison \(Format.watts(home))"))
            parts.append(ct < 0
                ? String(localized: "injection réseau \(Format.watts(-ct))")
                : String(localized: "Réseau public \(Format.watts(ct))"))
        } else {
            parts.append(String(localized: "Vers la maison \(Format.watts(state.outputHomePower))"))
            parts.append(String(localized: "Réseau public \(Format.watts(state.gridInputPower))"))
            parts.append(String(localized: "Soutirage direct du réseau non mesuré"))
        }
        if state.batteryFlow > 5 {
            parts.append(String(localized: "Batteries en charge \(Format.watts(state.batteryFlow))"))
        } else if state.batteryFlow < -5 {
            parts.append(String(localized: "Batteries en décharge \(Format.watts(-state.batteryFlow))"))
        } else {
            parts.append(String(localized: "Batteries au repos"))
        }
        if let soc = state.electricLevel {
            let percent = "\(Int(soc.rounded())) %"
            parts.append(String(localized: "Niveau de batterie \(percent)"))
        }
        if state.offGridPower > 1 {
            parts.append(String(localized: "Prise hors-réseau \(Format.watts(state.offGridPower))"))
        }
        return parts.joined(separator: ", ")
    }
}
