import Foundation

/// Énergies d'un jour et ce qui a réellement été mesuré : un total nul ne
/// dit pas, seul, si rien n'a été consommé ou si personne ne mesurait.
/// Même format JSON que `period_totals()` du collecteur 24/7.
public struct DayTotals: Codable, Equatable {
    public var day: String
    public var solarWh: Double
    public var homeWh: Double
    public var chargedWh: Double
    public var dischargedWh: Double
    public var gridToHomeWh: Double
    /// Tranches de 5 min où la maison a été mesurée (288 = journée entière).
    public var homeSlots: Int
    /// Échantillons du Smart CT : 0 = soutirage réseau inconnu ce jour-là.
    public var gridSamples: Int

    /// Soutirage réseau, nil quand aucun Smart CT n'a répondu ce jour-là.
    public var gridWh: Double? { gridSamples > 0 ? gridToHomeWh : nil }
    public var isMeasured: Bool { homeSlots > 0 }
    /// Au moins 90 % de la journée mesurée.
    public var isComplete: Bool { homeSlots * 10 >= DayCurves.bucketCount * 9 }

    public init(day: String, solarWh: Double, homeWh: Double, chargedWh: Double,
         dischargedWh: Double, gridToHomeWh: Double, homeSlots: Int, gridSamples: Int) {
        self.day = day
        self.solarWh = solarWh
        self.homeWh = homeWh
        self.chargedWh = chargedWh
        self.dischargedWh = dischargedWh
        self.gridToHomeWh = gridToHomeWh
        self.homeSlots = homeSlots
        self.gridSamples = gridSamples
    }

    public init(curves: DayCurves) {
        self.init(day: curves.day, solarWh: curves.solarWh, homeWh: curves.homeWh,
                  chargedWh: curves.chargedWh, dischargedWh: curves.dischargedWh,
                  gridToHomeWh: curves.gridToHomeWh,
                  homeSlots: curves.home.count.filter { $0 > 0 }.count,
                  gridSamples: curves.grid.count.reduce(0, +))
    }

    /// Fusion avec le même jour vu par une autre source (le Mac et le
    /// collecteur) : le plus grand de chaque valeur, comme `DayCurves.merging` —
    /// chaque source ne voit que ses propres périodes de mesure.
    public func merging(_ other: DayTotals) -> DayTotals {
        guard other.day == day else { return self }
        return DayTotals(day: day,
                         solarWh: max(solarWh, other.solarWh),
                         homeWh: max(homeWh, other.homeWh),
                         chargedWh: max(chargedWh, other.chargedWh),
                         dischargedWh: max(dischargedWh, other.dischargedWh),
                         gridToHomeWh: max(gridToHomeWh, other.gridToHomeWh),
                         homeSlots: max(homeSlots, other.homeSlots),
                         gridSamples: max(gridSamples, other.gridSamples))
    }
}

public enum PeriodKind: String, CaseIterable {
    case week, month, year
}

/// Une barre : un jour (semaine, mois) ou un mois (année). Les valeurs sont
/// nil quand aucun jour de la barre n'a été mesuré — un trou, jamais un zéro.
public struct PeriodBar: Identifiable, Equatable {
    public let id: String
    public let start: Date
    public var measuredDays = 0
    public var solarWh: Double?
    public var homeWh: Double?
    public var chargedWh: Double?
    public var dischargedWh: Double?
    /// nil si aucun jour de la barre n'a de mesure du Smart CT.
    public var gridWh: Double?

    fileprivate mutating func add(_ totals: DayTotals) {
        guard totals.isMeasured else { return }
        measuredDays += 1
        solarWh = (solarWh ?? 0) + totals.solarWh
        homeWh = (homeWh ?? 0) + totals.homeWh
        chargedWh = (chargedWh ?? 0) + totals.chargedWh
        dischargedWh = (dischargedWh ?? 0) + totals.dischargedWh
        if let grid = totals.gridWh { gridWh = (gridWh ?? 0) + grid }
    }
}

/// Totaux d'une période entière.
public struct PeriodSummary: Equatable {
    /// Jours écoulés de la période (jusqu'à aujourd'hui inclus).
    public var elapsedDays = 0
    public var measuredDays = 0
    /// Jours mesurés sur moins de 90 % de la journée.
    public var partialDays = 0
    public var solarWh: Double = 0
    public var homeWh: Double = 0
    public var chargedWh: Double = 0
    public var dischargedWh: Double = 0
    public var gridWh: Double?
}

/// Calendrier des périodes : semaines du lundi au dimanche quelle que soit la
/// locale, jours avancés par le calendrier (jamais par 86 400 s, faux les
/// jours de changement d'heure).
public enum PeriodCalendar {
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.timeZone = .current
        return calendar
    }()

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    public static func dayKey(_ date: Date) -> String { formatter.string(from: date) }
    public static func date(fromDayKey key: String) -> Date? { formatter.date(from: key) }

    private static func component(_ kind: PeriodKind) -> Calendar.Component {
        switch kind {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// Premier jour de la période contenant `date`, et premier jour de la suivante.
    public static func interval(_ kind: PeriodKind, containing date: Date) -> (start: Date, end: Date) {
        let interval = calendar.dateInterval(of: component(kind), for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
        return (interval.start, interval.end)
    }

    public static func shift(_ kind: PeriodKind, _ date: Date, by count: Int) -> Date {
        calendar.date(byAdding: component(kind), value: count, to: date) ?? date
    }

    /// Les jours de la période contenant `date`, dans l'ordre.
    public static func dayKeys(_ kind: PeriodKind, containing date: Date) -> [String] {
        let (start, end) = interval(kind, containing: date)
        var keys: [String] = []
        var day = start
        while day < end {
            keys.append(dayKey(day))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    /// Une barre par jour (semaine, mois) ou par mois (année).
    public static func bars(_ kind: PeriodKind, containing date: Date,
                     totals: [String: DayTotals]) -> [PeriodBar] {
        if kind == .year {
            var bars: [PeriodBar] = []
            var month = interval(.year, containing: date).start
            for _ in 0..<12 {
                var bar = PeriodBar(id: String(dayKey(month).prefix(7)), start: month)
                for key in dayKeys(.month, containing: month) {
                    if let day = totals[key] { bar.add(day) }
                }
                bars.append(bar)
                month = shift(.month, month, by: 1)
            }
            return bars
        }
        return dayKeys(kind, containing: date).compactMap { key in
            guard let start = Self.date(fromDayKey: key) else { return nil }
            var bar = PeriodBar(id: key, start: start)
            if let day = totals[key] { bar.add(day) }
            return bar
        }
    }

    public static func summary(_ kind: PeriodKind, containing date: Date,
                        totals: [String: DayTotals], today: String) -> PeriodSummary {
        var summary = PeriodSummary()
        for key in dayKeys(kind, containing: date) where key <= today {
            summary.elapsedDays += 1
            guard let day = totals[key], day.isMeasured else { continue }
            summary.measuredDays += 1
            if !day.isComplete { summary.partialDays += 1 }
            summary.solarWh += day.solarWh
            summary.homeWh += day.homeWh
            summary.chargedWh += day.chargedWh
            summary.dischargedWh += day.dischargedWh
            if let grid = day.gridWh { summary.gridWh = (summary.gridWh ?? 0) + grid }
        }
        return summary
    }
}
