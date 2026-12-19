import Foundation
import ZendureCore

/// Ce que l'installation faisait (ou devrait faire) à un instant : la scène,
/// la puce et l'inspecteur de Soleil lisent tous le même moment.
struct SunMoment: Equatable {
    enum Source: Equatable {
        /// Relevé en cours.
        case live
        /// Moyenne enregistrée de la tranche de 5 min.
        case measured
        /// Projection des prochaines heures.
        case forecast
        /// Rien d'enregistré ni de prévu : aucune valeur n'est avancée.
        case missing
    }

    var date: Date
    var source: Source
    var solar: Double?
    /// Consommation de la maison, soutirage compris.
    var home: Double?
    /// Puissance batterie signée : décharge > 0.
    var battery: Double?
    var level: Double?
    /// Soutirage du réseau.
    var grid: Double?
}

/// La bande de temps de Soleil : les mesures avant maintenant, la projection
/// après, dans une seule lecture. Logique pure, testée sans vue.
struct SunTimeline {
    /// Un quart d'heure de la frise ; nil là où rien n'est connu.
    struct Sample: Equatable {
        var date: Date
        var solar: Double?
        var home: Double?
        var isForecast: Bool
    }

    static let step: TimeInterval = 900
    static let reach: TimeInterval = 48 * 3600

    let now: Date
    let window: ClosedRange<Date>
    let samples: [Sample]
    /// Plus grande puissance de la frise (W), pour son échelle.
    let peak: Double

    private let days: [String: Means]
    private let steps: [EnergyForecast.Step]
    private let solarForecast: [SolarForecast.Point]
    private let calendar: Calendar

    private struct Means {
        let solar, home, battery, level, grid: [Double?]

        init(_ curves: DayCurves) {
            solar = curves.solar.means
            home = curves.home.means
            battery = curves.battery.means
            level = curves.soc.means
            grid = curves.grid.means
        }
    }

    init(now: Date, window: ClosedRange<Date>, days: [DayCurves], steps: [EnergyForecast.Step],
         solarForecast: [SolarForecast.Point], calendar: Calendar = .current) {
        self.now = now
        self.window = window
        self.days = Dictionary(days.filter(\.isValid).map { ($0.day, Means($0)) }, uniquingKeysWith: { $1 })
        self.steps = steps
        self.solarForecast = solarForecast
        self.calendar = calendar

        var samples: [Sample] = []
        var date = window.lowerBound
        while date < window.upperBound {
            let moment = Self.moment(at: date, now: now, days: self.days, steps: steps,
                                     solarForecast: solarForecast, calendar: calendar)
            samples.append(Sample(date: date, solar: moment.solar, home: moment.home, isForecast: date > now))
            date = date.addingTimeInterval(Self.step)
        }
        self.samples = samples
        peak = max(samples.reduce(0) { max($0, $1.solar ?? 0, $1.home ?? 0) }, 1)
    }

    /// Fenêtre affichée : 48 h de part et d'autre de maintenant. Un instant
    /// plus ancien (ouvert depuis Mesures) montre sa journée entre ses voisines.
    static func window(now: Date, selected: Date?, calendar: Calendar = .current) -> ClosedRange<Date> {
        let base = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / step).rounded(.down) * step)
        let recent = base.addingTimeInterval(-reach)...base.addingTimeInterval(reach)
        guard let selected, !recent.contains(selected) else { return recent }
        let day = calendar.startOfDay(for: selected)
        return day.addingTimeInterval(-24 * 3600)...day.addingTimeInterval(48 * 3600)
    }

    /// Clés des jours mesurés que couvre une fenêtre.
    static func dayKeys(in window: ClosedRange<Date>, now: Date, calendar: Calendar = .current) -> [String] {
        var keys: [String] = []
        var day = calendar.startOfDay(for: window.lowerBound)
        while day <= min(window.upperBound, now) {
            keys.append(DayKey.string(from: day, in: calendar.timeZone))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    func moment(at date: Date) -> SunMoment {
        Self.moment(at: date, now: now, days: days, steps: steps, solarForecast: solarForecast, calendar: calendar)
    }

    private static func moment(at date: Date, now: Date, days: [String: Means], steps: [EnergyForecast.Step],
                               solarForecast: [SolarForecast.Point], calendar: Calendar) -> SunMoment {
        let missing = SunMoment(date: date, source: .missing)
        if date > now {
            if let item = steps.first(where: { date >= $0.date && date < $0.date.addingTimeInterval(step) }) {
                return SunMoment(date: date, source: .forecast, solar: item.solarWatts, home: item.homeWatts,
                                 battery: item.batteryWatts, level: item.level, grid: item.gridWatts)
            }
            // Sans consommation type ni batterie connues, le soleil reste prévisible.
            if let point = solarForecast.first(where: { date >= $0.date && date < $0.date.addingTimeInterval(step) }) {
                return SunMoment(date: date, source: .forecast, solar: point.watts)
            }
            return missing
        }
        guard let day = days[DayKey.string(from: date, in: calendar.timeZone)] else { return missing }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let bucket = ((time.hour ?? 0) * 60 + (time.minute ?? 0)) / DayCurves.bucketMinutes
        guard day.solar.indices.contains(bucket), day.solar[bucket] != nil || day.home[bucket] != nil
        else { return missing }
        return SunMoment(date: date, source: .measured, solar: day.solar[bucket],
                         home: day.home[bucket].map { $0 + (day.grid[bucket] ?? 0) },
                         battery: day.battery[bucket], level: day.level[bucket], grid: day.grid[bucket])
    }

    /// Courbes 5 min mesurées d'un jour, pour les courbes au sol de la scène.
    func curves(on date: Date) -> (solar: [Double?], home: [Double?])? {
        guard let day = days[DayKey.string(from: date, in: calendar.timeZone)] else { return nil }
        return (day.solar, zip(day.home, day.grid).map { home, grid in home.map { $0 + (grid ?? 0) } })
    }
}
