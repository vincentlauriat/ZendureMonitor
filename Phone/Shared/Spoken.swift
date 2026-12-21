import Foundation

/// Valeurs telles que VoiceOver doit les dire : unités en toutes lettres
/// (« 1,8 kilowatt »), jamais « kW » épelé. Toujours en français, comme l'app.
enum Spoken {
    private static let locale = Locale(identifier: "fr_FR")

    static func power(_ watts: Double) -> String {
        let rounded = watts.rounded()
        return abs(rounded) >= 1000
            ? measurement(rounded / 1000, UnitPower.kilowatts, digits: 1)
            : measurement(rounded, UnitPower.watts, digits: 0)
    }

    static func energy(_ wh: Double) -> String {
        let rounded = wh.rounded()
        if abs(rounded) >= 1000 {
            return measurement(rounded / 1000, UnitEnergy.kilowattHours, digits: 1)
        }
        // Foundation ne connaît pas le wattheure.
        return "\(Int(rounded)) \(abs(rounded) < 2 ? "watt-heure" : "watt-heures")"
    }

    static func minutes(_ count: Int) -> String {
        measurement(Double(count), UnitDuration.minutes, digits: 0)
    }

    /// Niveau de batterie (0…100) ; « inconnu » plutôt qu'un tiret muet.
    static func level(_ soc: Double?) -> String {
        soc.map { "\(Int($0.rounded())) %" } ?? "inconnu"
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
