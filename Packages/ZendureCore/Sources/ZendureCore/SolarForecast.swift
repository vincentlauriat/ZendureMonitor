import Foundation

/// Prévision de production solaire, en logique pure : productible ciel clair
/// des champs de panneaux (`SolarGeometry`) à la position réelle du soleil
/// (`SunCalc`), atténué par la nébulosité horaire prévue (Kasten–Czeplak,
/// `EnergyMath.cloudFactor`).
public enum SolarForecast {
    public struct Point: Equatable {
        public var date: Date
        public var watts: Double

        public init(date: Date, watts: Double) {
            self.date = date
            self.watts = watts
        }
    }

    /// Nébulosité prévue (%) pour l'heure commençant à `hourStart`.
    public struct CloudCover: Equatable {
        public var hourStart: Date
        public var percent: Double

        public init(hourStart: Date, percent: Double) {
            self.hourStart = hourStart
            self.percent = percent
        }
    }

    /// Courbe prévue sur `hours` heures à partir de `start`, par pas de
    /// `stepMinutes`. Les points s'arrêtent là où la météo n'est plus connue :
    /// sans nébulosité, aucun chiffre n'est avancé (vide sans champs ni météo).
    public static func curve(calendar: Calendar = .current,
                      arrays: [PanelArray], latitude: Double, longitude: Double,
                      from start: Date, hours: Double = 24, stepMinutes: Int = 15,
                      cloudCover: [CloudCover], correction: SolarCorrection = .none) -> [Point] {
        guard !arrays.isEmpty, !cloudCover.isEmpty, stepMinutes > 0 else { return [] }
        let step = TimeInterval(stepMinutes * 60)
        let steps = Int((hours * 3600 / step).rounded(.down))
        var points: [Point] = []
        for index in 0..<steps {
            let date = start.addingTimeInterval(Double(index) * step)
            guard let cover = cover(at: date, in: cloudCover) else { break }
            let sun = SunCalc.compute(at: date, latitude: latitude, longitude: longitude,
                                      calendar: calendar)
            let clearSky = sun.elevation > 0
                ? SolarGeometry.clearSkyWatts(for: arrays, sunElevation: sun.elevation,
                                              sunAzimuth: sun.azimuth, correction: correction)
                : 0
            points.append(Point(date: date,
                                watts: clearSky * EnergyMath.cloudFactor(coverPercent: cover)))
        }
        return points
    }

    /// Énergie de la courbe (Wh) : chaque point vaut pour le pas qui le suit.
    public static func energyWh(_ points: [Point]) -> Double {
        guard points.count > 1 else { return 0 }
        let stepHours = points[1].date.timeIntervalSince(points[0].date) / 3600
        return points.reduce(0) { $0 + $1.watts * stepHours }
    }

    /// Nébulosité prévue à un instant, nil hors de la météo connue.
    public static func cover(at date: Date, in hourly: [CloudCover]) -> Double? {
        hourly.first { date >= $0.hourStart && date < $0.hourStart.addingTimeInterval(3600) }?.percent
    }
}
