import Foundation

/// Formatage commun (app + widget + tests).
public enum Format {
    public static func watts(_ value: Double) -> String {
        if abs(value) >= 1000 {
            return String(format: "%.2f kW", locale: .current, value / 1000)
        }
        return "\(Int(value.rounded())) W"
    }

    /// Shorter variant for the menu bar itself.
    public static func wattsCompact(_ value: Double) -> String {
        if abs(value) >= 1000 {
            return String(format: "%.1f kW", locale: .current, value / 1000)
        }
        return "\(Int(value.rounded())) W"
    }

    public static func kilowattHours(_ wh: Double) -> String {
        if wh >= 1000 {
            return String(format: "%.2f kWh", locale: .current, wh / 1000)
        }
        return "\(Int(wh.rounded())) Wh"
    }

    /// Money in the user's locale ("1,92 €" in French, "€1.92" in English).
    /// The kWh price is entered in euros, hence the EUR default.
    public static func currency(_ amount: Double, code: String = "EUR", locale: Locale = .current) -> String {
        amount.formatted(.currency(code: code).locale(locale))
    }

    /// Mass of CO₂ in kilograms, one decimal, locale-aware separator.
    public static func co2Kilograms(_ kg: Double, locale: Locale = .current) -> String {
        "\(kg.formatted(.number.precision(.fractionLength(1)).locale(locale))) kg"
    }

    /// Savings of `wh` produced: money at `pricePerKWh` and CO₂ avoided at
    /// `co2GramsPerKWh`, formatted for `locale`.
    public static func savings(wh: Double, pricePerKWh: Double, co2GramsPerKWh: Double,
                               locale: Locale = .current) -> (money: String, co2: String) {
        let kwh = max(0, wh) / 1000
        return (currency(kwh * pricePerKWh, locale: locale),
                co2Kilograms(kwh * co2GramsPerKWh / 1000, locale: locale))
    }

    /// Ratio 0…1 en pourcentage entier, « — » quand il est inconnu.
    public static func percent(_ ratio: Double?) -> String {
        ratio.map { "\(Int(($0 * 100).rounded())) %" } ?? "—"
    }

    public static func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total >= 60 { return "\(total / 60) h \(String(format: "%02d", total % 60))" }
        return "\(total) min"
    }
}
