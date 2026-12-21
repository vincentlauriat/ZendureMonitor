import Foundation

/// Un point daté d'une courbe prévue, dans l'unité affichée.
public struct ChartPoint: Equatable {
    public let date: Date
    public let value: Double

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}

/// Prévisions de l'écran Mesures pour aujourd'hui, dans l'unité de chaque
/// carte : le solaire sur toute la journée (ciel clair × nébulosité), le
/// reste simulé de maintenant à minuit avec la consommation type et les
/// réglages actuels de la batterie — la « situation actuelle » de Projections.
public struct TodayForecast {
    public enum Status: Equatable {
        case ready, noSite, noPanelArrays, loadingWeather
        case weatherError(String)
    }

    public let status: Status
    public let now: Date
    /// Production prévue (kW), minuit → minuit.
    public let solar: [ChartPoint]
    public let upcomingSolarWh: Double
    public let tomorrowSolarWh: Double?
    /// Batterie (kW, charge au-dessus de zéro), niveau (%), maison (kW), réseau (W).
    public let battery: [ChartPoint]
    public let level: [ChartPoint]
    public let home: [ChartPoint]
    public let grid: [ChartPoint]

    public init(status: Status, now: Date, solar: [ChartPoint], upcomingSolarWh: Double, tomorrowSolarWh: Double?,
                battery: [ChartPoint], level: [ChartPoint], home: [ChartPoint], grid: [ChartPoint]) {
        self.status = status
        self.now = now
        self.solar = solar
        self.upcomingSolarWh = upcomingSolarWh
        self.tomorrowSolarWh = tomorrowSolarWh
        self.battery = battery
        self.level = level
        self.home = home
        self.grid = grid
    }

    public var hasSimulation: Bool { !level.isEmpty }

    /// Calcul pur, appelé par `ProjectionCalculator` : profil et calibration
    /// sont ceux déjà calculés pour Projections (même source, mêmes chiffres).
    public static func make(_ source: ProjectionSource, loadProfile profile: [Double?],
                            calibration: EnergyForecast.Calibration?,
                            correction: SolarCorrection = .none) -> TodayForecast {
        let now = source.now, calendar = source.calendar
        let latitude = source.latitude, longitude = source.longitude
        let weatherError = source.weatherError
        let midnight = calendar.startOfDay(for: now)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: midnight)
            ?? midnight.addingTimeInterval(24 * 3600)
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 900).rounded(.down) * 900)
        let arrays = source.arrays
        let hasSite = latitude != 0 || longitude != 0
        let cloud = source.hourlyCloud
        func curve(from: Date, to: Date) -> [SolarForecast.Point] {
            guard hasSite, to > from else { return [] }
            return SolarForecast.curve(calendar: calendar, arrays: arrays, latitude: latitude, longitude: longitude,
                                       from: from, hours: to.timeIntervalSince(from) / 3600, cloudCover: cloud,
                                       correction: correction)
        }
        // Passé et avenir calculés séparément : une météo sans les heures
        // passées n'efface pas la prévision à venir.
        let past = curve(from: midnight, to: start)
        let upcoming = curve(from: start, to: nextMidnight)
        let tomorrow = curve(from: nextMidnight, to: nextMidnight.addingTimeInterval(24 * 3600))
        let status: Status = if !hasSite {
            .noSite
        } else if arrays.isEmpty {
            .noPanelArrays
        } else if past.isEmpty && upcoming.isEmpty {
            weatherError.map(Status.weatherError) ?? .loadingWeather
        } else {
            .ready
        }

        var steps: [EnergyForecast.Step] = []
        var startLevel: Double?
        if let state = source.battery, let level = state.electricLevel, !upcoming.isEmpty {
            if let calibration, profile.contains(where: { $0 != nil }) {
                let current = CurrentBattery(
                    level: level, knownFloor: state.socMin, knownCeiling: state.socMax,
                    outputLimit: state.outputLimit.flatMap { $0 > 0 ? $0 : nil })
                let battery = EnergyForecast.Battery(level: level, floor: current.floor,
                                                     ceiling: max(current.ceiling, current.floor),
                                                     outputLimit: current.outputLimit)
                steps = EnergyForecast.simulate(battery: battery, calibration: calibration, solar: upcoming) {
                    EnergyForecast.value(of: profile, at: $0, calendar: calendar)
                }
                startLevel = level
            }
        }
        let quarter: TimeInterval = 900
        return TodayForecast(
            status: status, now: now,
            solar: (past + upcoming).map { ChartPoint(date: $0.date, value: $0.watts / 1000) },
            upcomingSolarWh: SolarForecast.energyWh(upcoming),
            tomorrowSolarWh: tomorrow.isEmpty ? nil : SolarForecast.energyWh(tomorrow),
            // Batterie stockée décharge > 0, affichée charge en haut.
            battery: steps.map { ChartPoint(date: $0.date, value: -$0.batteryWatts / 1000) },
            level: steps.isEmpty ? [] : [ChartPoint(date: start, value: startLevel ?? 0)]
                + steps.map { ChartPoint(date: $0.date.addingTimeInterval(quarter), value: $0.level) },
            home: steps.map { ChartPoint(date: $0.date, value: $0.homeWatts / 1000) },
            grid: steps.map { ChartPoint(date: $0.date, value: $0.gridWatts) })
    }
}
