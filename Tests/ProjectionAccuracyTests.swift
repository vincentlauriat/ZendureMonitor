import XCTest
@testable import ZendureCore

/// Écarts trouvés en rejouant les projections sur trois semaines mesurées
/// (décembre 2026) : ciel voilé, réserve de deux batteries, Smart CT muet.
final class ProjectionAccuracyTests: XCTestCase {
    private let array = PanelArray(peakWatts: 5000, azimuth: 180, tilt: 0)
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()
    private var midnight: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 5))! }

    // MARK: - Rayonnement

    /// Open-Meteo date le rayonnement de la fin de l'heure moyennée.
    func testIrradianceBelongsToTheHourBefore() {
        let sky = OpenMeteo.hourlySky(time: [0, 3600, 7200], cloud: [10, 20, nil],
                                      direct: [1, 500, nil], diffuse: [2, 80, 90])
        XCTAssertEqual(sky, [
            .init(hourStart: Date(timeIntervalSince1970: 0), percent: 10, irradiance: .init(direct: 500, diffuse: 80)),
            // Direct absent : la nébulosité seule.
            .init(hourStart: Date(timeIntervalSince1970: 3600), percent: 20),
        ])
    }

    func testWeatherWithoutIrradianceKeepsTheCloudCover() {
        XCTAssertEqual(OpenMeteo.hourlySky(time: [0], cloud: [40], direct: [], diffuse: []),
                       [.init(hourStart: Date(timeIntervalSince1970: 0), percent: 40)])
    }

    /// Panneau à plat : direct × sin(élévation) + diffus.
    func testIrradianceOnAFlatPanel() {
        let correction = SolarCorrection(gain: 3, irradianceGain: 1.1)
        let watts = SolarGeometry.watts(for: [array], irradiance: .init(direct: 600, diffuse: 100),
                                        sunElevation: 30, sunAzimuth: 180, correction: correction)
        XCTAssertEqual(watts, 5000 * (600 * 0.5 + 100) / 1000 * SolarGeometry.systemEfficiency * 1.1, accuracy: 0.01)
        XCTAssertEqual(SolarGeometry.watts(for: [array], irradiance: .init(direct: 600, diffuse: 100),
                                           sunElevation: -1, sunAzimuth: 180), 0)
    }

    /// Voile de cirrus : couvert à 100 %, mais le rayonnement passe.
    func testThinCloudDoesNotHideTheSun() {
        func noon(_ irradiance: SolarForecast.Irradiance?) -> Double {
            let start = midnight.addingTimeInterval(12 * 3600)
            return SolarForecast.curve(calendar: calendar, arrays: [array], latitude: 43.7, longitude: 7.25, from: start,
                                       hours: 1, cloudCover: [.init(hourStart: start, percent: 100, irradiance: irradiance)])[0].watts
        }
        XCTAssertGreaterThan(noon(.init(direct: 550, diffuse: 110)), noon(nil) * 2)
    }

    /// Le calage au rayonnement s'apprend même sans ciel dégagé.
    func testIrradianceGainIsLearntUnderClouds() throws {
        let sky = (0..<24).map { hour in
            SolarForecast.CloudCover(hourStart: midnight.addingTimeInterval(Double(hour) * 3600), percent: 90,
                                     irradiance: .init(direct: 200, diffuse: 90))
        }
        var day = DayCurves(day: "2026-12-05")
        for bucket in 0..<DayCurves.bucketCount {
            let date = midnight.addingTimeInterval(Double(bucket) * 300 + 150)
            let sun = SunCalc.compute(at: date, latitude: 43.7, longitude: 7.25, calendar: calendar)
            let model = SolarGeometry.watts(for: [array], irradiance: .init(direct: 200, diffuse: 90),
                                            sunElevation: sun.elevation, sunAzimuth: sun.azimuth)
            day.ingest(.init(solar: model * 1.2, home: 0, battery: 0, soc: 50), at: date,
                       minuteOfDay: bucket * 5, maxDt: 600)
        }
        let gain = SolarGain.irradianceEstimate(days: [day], arrays: [array], latitude: 43.7, longitude: 7.25,
                                                cloudCover: sky, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(gain), 1.2, accuracy: 0.01)
        XCTAssertNil(SolarGain.estimate(days: [day], arrays: [array], latitude: 43.7, longitude: 7.25,
                                        cloudCover: sky, calendar: calendar))
    }

    // MARK: - Réserve de plusieurs batteries

    func testSharedLimitIsWeightedAndNeedsEveryDevice() {
        XCTAssertEqual(BatteryReading.sharedLimit([(20, 3), (20, 3)]), 20)
        XCTAssertEqual(try XCTUnwrap(BatteryReading.sharedLimit([(10, 3), (30, 1)])), 15, accuracy: 0.001)
        XCTAssertNil(BatteryReading.sharedLimit([(20, 3), (nil, 1)]))
        XCTAssertNil(BatteryReading.sharedLimit([]))
    }

    // MARK: - Smart CT muet

    private func day(_ key: String, home: Double, grid: Double?, level: Double) -> DayCurves {
        var day = DayCurves(day: key)
        for bucket in 0..<DayCurves.bucketCount {
            day.ingest(.init(solar: 0, home: home, battery: 0, soc: level, gridToHome: grid),
                       at: midnight.addingTimeInterval(Double(bucket) * 300), minuteOfDay: bucket * 5, maxDt: 600)
        }
        return day
    }

    /// Batterie à sa réserve et Smart CT muet : la maison n'est pas éteinte.
    func testUnmeasuredHomeAtTheReserveIsIgnored() {
        let measured = ["2026-12-01", "2026-12-02"].map { day($0, home: 400, grid: 400, level: 20) }
        let blind = ["2026-12-03", "2026-12-04"].map { day($0, home: 0, grid: nil, level: 20) }
        XCTAssertEqual(EnergyForecast.loadProfile(measured + blind, floor: 20)[0], 400)
        // Rien de mieux : ces mesures restent la seule information.
        XCTAssertEqual(EnergyForecast.loadProfile(blind, floor: 20)[0], 0)
    }

    /// Au-dessus de la réserve, la batterie fournit la maison : la mesure compte.
    func testUnmeasuredHomeAboveTheReserveCounts() {
        let days = [day("2026-12-01", home: 400, grid: 0, level: 60), day("2026-12-02", home: 400, grid: 0, level: 60),
                    day("2026-12-03", home: 100, grid: nil, level: 60)]
        XCTAssertEqual(try XCTUnwrap(EnergyForecast.loadProfile(days, floor: 20)[0]), 300, accuracy: 0.001)
    }

    // MARK: - Du relevé à la projection

    /// Météo d'hier à après-demain : les autres jours fictifs ne produisent rien.
    private func skies(direct: Double, percent: Double) -> [SolarForecast.CloudCover] {
        (-24..<72).map {
            .init(hourStart: midnight.addingTimeInterval(Double($0) * 3600), percent: percent,
                  irradiance: .init(direct: direct, diffuse: 90))
        }
    }

    private func source(recent: [DayCurves], sky: [SolarForecast.CloudCover], previous: Double? = nil) -> ProjectionSource {
        ProjectionSource(now: midnight, calendar: calendar, latitude: 43.7, longitude: 7.25, arrays: [array],
                         hourlyCloud: sky, weatherError: nil, recentDays: recent, todayCurves: DayCurves(day: "2026-12-05"),
                         battery: BatteryReading(electricLevel: 50, socMin: 20, batteryCapacityWh: 10_000),
                         previousIrradianceGain: previous)
    }

    /// Sans jour récent, le dernier calage appris sert encore.
    func testStoredIrradianceGainIsUsedUntilAnotherIsLearnt() {
        let result = ProjectionCalculator.result(source(recent: [], sky: skies(direct: 500, percent: 0), previous: 1.3))
        XCTAssertNil(result.learntIrradianceGain)
        XCTAssertEqual(result.correction.irradianceGain, 1.3)
    }

    /// Calage au rayonnement appris sous un voile, réserve de l'appareil et
    /// nuits sans Smart CT : tout arrive jusqu'au résultat.
    func testResultUsesTheLearntGainAndTheReserve() throws {
        var veiled = DayCurves(day: "2026-12-04")
        let start = midnight.addingTimeInterval(-86400)
        for bucket in 0..<DayCurves.bucketCount {
            let date = start.addingTimeInterval(Double(bucket) * 300 + 150)
            let sun = SunCalc.compute(at: date, latitude: 43.7, longitude: 7.25, calendar: calendar)
            let model = SolarGeometry.watts(for: [array], irradiance: .init(direct: 500, diffuse: 90),
                                            sunElevation: sun.elevation, sunAzimuth: sun.azimuth)
            veiled.ingest(.init(solar: model * 1.5, home: 400, battery: 0, soc: 50, gridToHome: 0), at: date,
                          minuteOfDay: bucket * 5, maxDt: 600)
        }
        let days = [veiled, day("2026-12-03", home: 400, grid: 400, level: 20), day("2026-12-02", home: 0, grid: nil, level: 20)]
        let result = ProjectionCalculator.result(source(recent: days, sky: skies(direct: 500, percent: 100)))
        let inputs = try XCTUnwrap(result.inputs[24])
        XCTAssertEqual(try XCTUnwrap(result.correction.irradianceGain), 1.5, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(inputs.loadProfile[0]), 400, accuracy: 0.001)
        XCTAssertEqual(inputs.current?.floor, 20)
        // Le calage ciel clair n'est pas appris : la prévision reste sous « Ciel clair ».
        XCTAssertNil(result.learntGain)
        for (clear, forecast) in zip(try XCTUnwrap(inputs.solar[.clear]), try XCTUnwrap(inputs.solar[.forecast])) {
            XCTAssertGreaterThanOrEqual(clear.watts, forecast.watts)
        }
    }

    /// Le calage au rayonnement passe du Mac à l'iPhone ; un ancien envoi se lit encore.
    func testPublishedSettingsCarryTheIrradianceGain() throws {
        let sent = InstallationSettings(latitude: 1, longitude: 2, arrays: [array],
                                        correction: SolarCorrection(gain: 1.26, irradianceGain: 1.02))
        let data = try sent.encoded()
        XCTAssertEqual(InstallationSettings.decode(data)?.correction.irradianceGain, 1.02)
        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["irradianceGain"] = nil
        let read = InstallationSettings.decode(try JSONSerialization.data(withJSONObject: older))
        XCTAssertEqual(read?.solarGain, 1.26)
        XCTAssertNil(try XCTUnwrap(read).irradianceGain)
    }
}
