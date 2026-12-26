import Foundation

/// Prévision de production solaire, en logique pure : productible ciel clair
/// des champs de panneaux (`SolarGeometry`) à la position réelle du soleil
/// (`SunCalc`), avec le rayonnement direct et diffus prévu heure par heure ou,
/// quand la météo ne le donne pas, atténué par la nébulosité (Kasten–Czeplak,
/// `EnergyMath.cloudFactor`). La nébulosité seule compte un voile de cirrus
/// comme un ciel bouché : sur trois semaines de décembre mesurées, un ciel
/// annoncé couvert à 100 % a donné jusqu'à quatre fois la production prévue.
public enum SolarForecast {
    public struct Point: Equatable {
        public var date: Date
        public var watts: Double

        public init(date: Date, watts: Double) {
            self.date = date
            self.watts = watts
        }
    }

    /// Ciel prévu pour l'heure commençant à `hourStart` : nébulosité (%) et,
    /// quand la météo le donne, rayonnement moyen de cette heure.
    public struct CloudCover: Equatable {
        public var hourStart: Date
        public var percent: Double
        public var irradiance: Irradiance?

        public init(hourStart: Date, percent: Double, irradiance: Irradiance? = nil) {
            self.hourStart = hourStart
            self.percent = percent
            self.irradiance = irradiance
        }
    }

    /// Rayonnement (W/m²) : direct face au soleil, diffus sur un plan horizontal.
    public struct Irradiance: Equatable {
        public var direct: Double
        public var diffuse: Double

        public init(direct: Double, diffuse: Double) {
            self.direct = direct
            self.diffuse = diffuse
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
            guard let sky = sky(at: date, in: cloudCover) else { break }
            let sun = SunCalc.compute(at: date, latitude: latitude, longitude: longitude,
                                      calendar: calendar)
            points.append(Point(date: date, watts: sun.elevation > 0
                                ? watts(sky, arrays: arrays, sunElevation: sun.elevation,
                                        sunAzimuth: sun.azimuth, correction: correction) : 0))
        }
        return points
    }

    /// Production attendue sous ce ciel (W).
    public static func watts(_ sky: CloudCover, arrays: [PanelArray], sunElevation: Double, sunAzimuth: Double,
                      correction: SolarCorrection) -> Double {
        if let irradiance = sky.irradiance {
            return SolarGeometry.watts(for: arrays, irradiance: irradiance, sunElevation: sunElevation,
                                       sunAzimuth: sunAzimuth, correction: correction)
        }
        return SolarGeometry.clearSkyWatts(for: arrays, sunElevation: sunElevation, sunAzimuth: sunAzimuth,
                                           correction: correction) * EnergyMath.cloudFactor(coverPercent: sky.percent)
    }

    /// Énergie de la courbe (Wh) : chaque point vaut pour le pas qui le suit.
    public static func energyWh(_ points: [Point]) -> Double {
        guard points.count > 1 else { return 0 }
        let stepHours = points[1].date.timeIntervalSince(points[0].date) / 3600
        return points.reduce(0) { $0 + $1.watts * stepHours }
    }

    /// Nébulosité prévue à un instant, nil hors de la météo connue.
    public static func cover(at date: Date, in hourly: [CloudCover]) -> Double? {
        sky(at: date, in: hourly)?.percent
    }

    /// Ciel prévu à un instant, nil hors de la météo connue.
    public static func sky(at date: Date, in hourly: [CloudCover]) -> CloudCover? {
        hourly.first { date >= $0.hourStart && date < $0.hourStart.addingTimeInterval(3600) }
    }
}
