import Foundation

/// Prix du kWh acheté au réseau : un prix unique, ou heures pleines / heures
/// creuses (une ou deux plages horaires murales, qui peuvent passer minuit).
///
/// Les plages se lisent à l'heure murale du calendrier fourni, comme les
/// courbes de `DayCurves` : les jours de changement d'heure, 22:00–06:00 dure
/// 7 h réelles au printemps et 9 h à l'automne. Début inclus, fin exclue ;
/// une plage dont le début égale la fin est vide.
public struct Tariff: Equatable, Sendable {
    /// Plage horaire murale, en minutes depuis minuit (0..<1440).
    public struct TimeRange: Equatable, Sendable {
        public var startMinute: Int
        public var endMinute: Int

        public init(startMinute: Int, endMinute: Int) {
            self.startMinute = Self.wrap(startMinute)
            self.endMinute = Self.wrap(endMinute)
        }

        /// « 22:00 » → 1320.
        public init(start: (hour: Int, minute: Int), end: (hour: Int, minute: Int)) {
            self.init(startMinute: start.hour * 60 + start.minute, endMinute: end.hour * 60 + end.minute)
        }

        public func contains(minuteOfDay minute: Int) -> Bool {
            if startMinute == endMinute { return false }
            if startMinute < endMinute { return minute >= startMinute && minute < endMinute }
            return minute >= startMinute || minute < endMinute   // passe minuit
        }

        private static func wrap(_ minute: Int) -> Int { ((minute % 1440) + 1440) % 1440 }
    }

    /// Prix unique, ou prix des heures pleines.
    public var peakPrice: Double
    /// Prix des heures creuses (ignoré sans plage).
    public var offPeakPrice: Double
    /// Plages des heures creuses ; vide = prix unique.
    public var offPeakRanges: [TimeRange]

    public init(peakPrice: Double, offPeakPrice: Double, offPeakRanges: [TimeRange]) {
        self.peakPrice = peakPrice
        self.offPeakPrice = offPeakPrice
        self.offPeakRanges = offPeakRanges
    }

    public static func single(_ price: Double) -> Tariff {
        Tariff(peakPrice: price, offPeakPrice: price, offPeakRanges: [])
    }

    /// Des heures creuses sont configurées (au moins une plage non vide).
    public var hasOffPeak: Bool { offPeakRanges.contains { $0.startMinute != $0.endMinute } }

    public func isOffPeak(at date: Date, calendar: Calendar = .current) -> Bool {
        guard hasOffPeak else { return false }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = time.hour, let minute = time.minute else { return false }
        let minuteOfDay = hour * 60 + minute
        return offPeakRanges.contains { $0.contains(minuteOfDay: minuteOfDay) }
    }

    /// Prix du kWh à cet instant.
    public func price(at date: Date, calendar: Calendar = .current) -> Double {
        isOffPeak(at: date, calendar: calendar) ? offPeakPrice : peakPrice
    }

    /// Coût d'une puissance constante par pas : chaque pas `(date, watts)`
    /// dure `stepSeconds` à partir de `date`. Le pas est découpé à la minute,
    /// pour qu'une plage qui commence au milieu d'un pas soit comptée juste.
    public func cost(_ steps: [(date: Date, watts: Double)], stepSeconds: TimeInterval = 900,
                     calendar: Calendar = .current) -> Double {
        let stepHours = stepSeconds / 3600
        guard hasOffPeak else {
            return steps.reduce(0) { $0 + $1.watts * stepHours } / 1000 * peakPrice
        }
        let minutes = max(Int((stepSeconds / 60).rounded()), 1)
        let sliceHours = stepHours / Double(minutes)
        var total = 0.0
        for step in steps where step.watts != 0 {
            for slice in 0..<minutes {
                let price = price(at: step.date.addingTimeInterval(Double(slice) * 60), calendar: calendar)
                total += step.watts * sliceHours / 1000 * price
            }
        }
        return total
    }
}
