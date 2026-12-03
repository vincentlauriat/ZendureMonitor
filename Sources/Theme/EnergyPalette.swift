import AppKit
import SwiftUI
import ZendureCore

/// Couleurs des rôles énergétiques, source unique pour toute l'app : une teinte
/// par source physique (EnergyPalette.xcassets, variantes clair, sombre
/// et contraste élevé). Le SENS n'est jamais une teinte : charge / décharge et
/// soutirage / injection se lisent au signe (au-dessus / au-dessous de zéro),
/// aux flèches ▲/▼ et au texte.
enum EnergyPalette {
    /// Noms des jeux de couleurs dans EnergyPalette.xcassets (app et widget).
    static let solarName = "EnergySolar"
    static let homeName = "EnergyHome"
    static let batteryName = "EnergyBattery"
    static let gridName = "EnergyGrid"

    static let solar = Color(solarName)
    static let home = Color(homeName)
    static let battery = Color(batteryName)
    static let grid = Color(gridName)

    /// Prise hors-réseau : une consommation, comme la maison.
    static let outlet = home

    /// Couleur d'état du niveau de charge : rouge (faible) et orange (à
    /// surveiller) sont des couleurs d'ÉTAT système, toujours accompagnées du
    /// pourcentage en texte ; au-delà, la teinte batterie.
    static func soc(_ soc: Double) -> Color {
        switch BatteryLevel.severity(soc) {
        case .low: .red
        case .warning: .orange
        case .normal: battery
        }
    }

    /// Variante AppKit figée (sRGB) pour SceneKit : un matériau ne suit pas
    /// l'apparence, on résout donc une fois sous l'apparence sombre — la scène
    /// est un ciel, pas un fond de fenêtre, et les billes sont émissives.
    static func sceneColor(_ name: String) -> NSColor {
        var resolved = NSColor.white
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            if let color = NSColor(named: name)?.usingColorSpace(.sRGB) {
                resolved = color
            }
        }
        return resolved
    }
}
