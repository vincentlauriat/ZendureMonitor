import Foundation

/// Valeurs telles que VoiceOver doit les dire : unités en toutes lettres
/// (« 1,8 kilowatt »), jamais « kW » épelé. Toujours en français, comme l'app.
enum Spoken {
    private static let locale = Locale(identifier: "fr_FR")

    /// Deux décimales, comme les valeurs affichées dans l'app (`Format.watts`).
    static func power(_ watts: Double) -> String { power(watts, digits: 2) }

    /// `digits` : décimales des kilowatts (une seule dans le widget).
    static func power(_ watts: Double, digits: Int) -> String {
        let rounded = watts.rounded()
        // -0,3 s'arrondit à « -0 », que VoiceOver lirait « moins zéro ».
        if rounded == 0 { return measurement(0, UnitPower.watts, digits: 0) }
        return abs(rounded) >= 1000
            ? measurement(rounded / 1000, UnitPower.kilowatts, digits: digits)
            : measurement(rounded, UnitPower.watts, digits: 0)
    }

    static func energy(_ wh: Double) -> String {
        let rounded = wh.rounded()
        if abs(rounded) >= 1000 {
            return measurement(rounded / 1000, UnitEnergy.kilowattHours, digits: 2)
        }
        // Foundation ne connaît pas le wattheure.
        return "\(Int(rounded)) \(abs(rounded) < 2 ? "watt-heure" : "watt-heures")"
    }

    static func minutes(_ count: Int) -> String {
        measurement(Double(count), UnitDuration.minutes, digits: 0)
    }

    /// Niveau de batterie (0…100) ; « niveau inconnu » plutôt qu'un tiret muet.
    static func level(_ soc: Double?) -> String {
        soc.map { "\(Int($0.rounded())) %" } ?? "niveau inconnu"
    }

    static func packs(_ count: Int) -> String {
        count == 1 ? String(localized: "1 pack") : String(localized: "\(count) packs")
    }

    private static func measurement<U: Dimension>(_ value: Double, _ unit: U, digits: Int) -> String {
        Measurement(value: value, unit: unit)
            .formatted(.measurement(width: .wide, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0...digits)))
                .locale(locale))
            .replacingOccurrences(of: "\u{a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
    }
}
