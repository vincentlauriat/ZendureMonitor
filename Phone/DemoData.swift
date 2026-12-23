import Foundation
import ZendureCore

/// Installation fictive (deux SolarFlow, Smart CT) pour les captures et la
/// démonstration : midi de printemps, batterie en charge, un peu d'export.
enum DemoData {
    static let now = CollectorNow(
        ts: Int(Date().timeIntervalSince1970), age: 2,
        solar: 1840, home: 520, battery: -1100, soc: 68, gridToHome: 0, ct: -220,
        outputHome: 740, gridIn: 0, packs: 4,
        devices: [
            .init(solar: 980, outputHome: 400, gridIn: 0, packIn: 0, packOut: 580, soc: 70, packs: 2,
                  socMin: 10, socMax: 100, outputLimit: 800, packTypes: [350, 350]),
            .init(solar: 860, outputHome: 340, gridIn: 0, packIn: 0, packOut: 520, soc: 66, packs: 2,
                  socMin: 10, socMax: 100, outputLimit: 800, packTypes: [350, 350]),
        ],
        lastError: nil)

    /// Journée jusqu'à 13 h : soleil en cloche, maison de fond, réseau la nuit.
    static func curves() -> DayCurves {
        var day = DayCurves(day: DayKey.string(from: Date()))
        let start = Calendar.current.startOfDay(for: Date())
        for minute in stride(from: 0, through: 13 * 60, by: 5) {
            let hour = Double(minute) / 60
            let solar = max(0, sin((hour - 7) / 12 * .pi)) * 2100
            let peaks: Double = (hour > 6.5 && hour < 8.5 ? 900 : 0) + (hour > 11.5 ? 250 : 0)
            let home: Double = 300 + peaks
            let fromBattery: Double = solar < home ? min(home - solar, 600) : 0
            let grid: Double = max(0, home - solar - fromBattery)
            let battery: Double = solar > home ? -min(solar - home, 1200) : fromBattery
            day.ingest(.init(solar: solar, home: home, battery: battery,
                             soc: 30 + hour * 3, gridToHome: grid),
                       at: start.addingTimeInterval(Double(minute) * 60),
                       minuteOfDay: minute, maxDt: 600)
        }
        return day
    }
}

extension DemoData {
    /// Jours passés fictifs : production en cloche sur la saison, maison stable.
    static func totals(days: [String]) -> [DayTotals] {
        days.enumerated().map { index, day in
            let solar = 6000 + 2500 * sin(Double(index) * 0.7)
            let home = 7200 + 600 * cos(Double(index) * 1.3)
            let grid = max(300, home - solar * 0.85)
            return DayTotals(day: day, solarWh: solar, homeWh: home, chargedWh: solar * 0.45,
                             dischargedWh: solar * 0.4, gridToHomeWh: grid, homeSlots: 288,
                             gridSamples: 5000, matchedHomeWh: home, matchedGridWh: grid,
                             matchedSlots: 288)
        }
    }
}

extension DemoData {
    /// Installation fictive pour Projections : position de pure convention
    /// (45° N, longitude du fuseau de l'appareil, pour un midi solaire vers
    /// midi), deux champs de panneaux, aucun calage ni ombrage.
    static func settings() -> InstallationSettings {
        let longitude = Double(TimeZone.current.secondsFromGMT()) / 3600 * 15
        return InstallationSettings(
            latitude: 45, longitude: longitude,
            arrays: [PanelArray(peakWatts: 1800, azimuth: 180, tilt: 35),
                     PanelArray(peakWatts: 1200, azimuth: 225, tilt: 30)],
            correction: SolarCorrection(gain: 1, shading: [:]))
    }

    /// Nébulosité fictive heure par heure, des 7 derniers jours à après-demain.
    static func weather(now: Date = Date()) -> OpenMeteo.Weather {
        let first = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: now)) ?? now
        let cloud = (0..<(11 * 24)).map { hour in
            SolarForecast.CloudCover(hourStart: first.addingTimeInterval(Double(hour) * 3600),
                                     percent: 45 + 35 * sin(Double(hour) / 9))
        }
        return OpenMeteo.Weather(temperature: 9, cloudCover: 40, weatherCode: 2, sunshineForecastSec: nil,
                                 hourlyCloud: cloud, fetchedAt: now)
    }

    /// Les `count` jours entiers qui précèdent aujourd'hui (le plus récent
    /// d'abord).
    static func recentDays(count: Int = 7, now: Date = Date()) -> [DayCurves] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (1...count).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
                .flatMap { measuredDay(DayKey.string(from: $0), now: now) }
        }
    }

    /// Un jour fictif, arrêté à maintenant si c'est aujourd'hui : soleil en
    /// cloche, pointes du matin et du soir, batterie de 9,6 kWh qui charge le
    /// surplus et couvre la maison jusqu'à sa réserve.
    static func measuredDay(_ key: String, now: Date = Date()) -> DayCurves? {
        guard let start = DayKey.date(from: key), start <= now else { return nil }
        let calendar = Calendar.current
        let offset = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: now)).day ?? 0
        let end = offset == 0 ? Int(now.timeIntervalSince(start) / 60) : 24 * 60
        var day = DayCurves(day: key)
        var soc = 40.0 + Double(offset % 3) * 5
        let peak = 1700 + 500 * sin(Double(offset))
        for minute in stride(from: 0, to: min(end, 24 * 60), by: 5) {
            let hour = Double(minute) / 60
            let solar = max(0, sin((hour - 8) / 9 * .pi)) * peak
            let peaks: Double = (hour > 6.5 && hour < 8.5 ? 900 : 0) + (hour > 18 && hour < 22 ? 600 : 0)
            let home = 320 + peaks
            var battery = 0.0
            if solar > home, soc < 100 {
                battery = -min(solar - home, 1200)
            } else if solar < home, soc > 10 {
                battery = min(home - solar, 800)
            }
            let grid = max(0, home - solar - max(battery, 0))
            day.ingest(.init(solar: solar, home: home, battery: battery, soc: soc, gridToHome: grid),
                       at: start.addingTimeInterval(Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
            // 9 600 Wh : 96 Wh par point de niveau.
            soc = min(100, max(10, soc - battery * 5 / 60 / 96))
        }
        return day
    }
}
