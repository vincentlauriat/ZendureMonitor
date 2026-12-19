import XCTest
@testable import ZendureCore

final class ShadingTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()
    private let lat = 43.7
    private let lon = 7.25

    /// Un mur de 10 m de haut, 10 m au sud, large de 20 m.
    private let southWall = Shading.Obstacle(
        footprint: [.init(east: -10, north: -10), .init(east: 10, north: -10),
                    .init(east: 10, north: -12), .init(east: -10, north: -12)], height: 10)

    private func profile(height: Double = 0, side: Double = 0,
                         _ obstacles: [Shading.Obstacle]) -> Shading.Profile {
        Shading.profile(center: .init(east: 0, north: 0), height: height, side: side, obstacles: obstacles)
    }

    func testWallHidesTheSunBelowItsElevation() {
        let p = profile([southWall])
        // 10 m de haut à 10 m : 45° plein sud.
        XCTAssertEqual(p.shadedFraction(sunElevation: 44, sunAzimuth: 180), 1)
        XCTAssertEqual(p.shadedFraction(sunElevation: 46, sunAzimuth: 180), 0)
        // Au nord, à l'est : dégagé.
        XCTAssertEqual(p.shadedFraction(sunElevation: 5, sunAzimuth: 0), 0)
        XCTAssertEqual(p.shadedFraction(sunElevation: 5, sunAzimuth: 90), 0)
        // Soleil couché : pas d'ombre à compter.
        XCTAssertEqual(p.shadedFraction(sunElevation: -1, sunAzimuth: 180), 0)
    }

    func testHigherPanelsSeeOverTheWall() {
        XCTAssertEqual(profile(height: 10, [southWall]).shadedFraction(sunElevation: 1, sunAzimuth: 180), 0)
        // À 5 m, il reste 5 m de mur à 10 m : ~26,6°.
        let half = profile(height: 5, [southWall])
        XCTAssertEqual(half.shadedFraction(sunElevation: 26, sunAzimuth: 180), 1)
        XCTAssertEqual(half.shadedFraction(sunElevation: 27, sunAzimuth: 180), 0)
    }

    func testPartialShade() {
        // Champ de 8 m : ses coins sud sont à 6 m du mur, ses coins nord à 14 m.
        let fraction = profile(side: 8, [southWall]).shadedFraction(sunElevation: 50, sunAzimuth: 180)
        XCTAssertEqual(fraction, 0.4, accuracy: 1e-9)
    }

    func testTheSupportingBuildingCastsNoShade() {
        let roof = Shading.Obstacle(footprint: [.init(east: -5, north: -5), .init(east: 5, north: -5),
                                                .init(east: 5, north: 5), .init(east: -5, north: 5)], height: 8)
        XCTAssertEqual(profile(height: 6, side: 2, [roof]).shadedFraction(sunElevation: 1, sunAzimuth: 180), 0)
    }

    /// Champ mitoyen d'un bâtiment plus haut : le côté dégagé reste au soleil.
    func testCornersInsideAPartyWallAreIgnored() {
        let neighbour = Shading.Obstacle(footprint: [.init(east: 1, north: -10), .init(east: 11, north: -10),
                                                     .init(east: 11, north: 10), .init(east: 1, north: 10)], height: 9)
        let p = profile(height: 6, side: 3.2, [neighbour])
        XCTAssertEqual(p.shadedFraction(sunElevation: 10, sunAzimuth: 270), 0)
        XCTAssertEqual(p.shadedFraction(sunElevation: 10, sunAzimuth: 90), 1)
    }

    func testDayReportsSpansAndLoss() throws {
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!
        let track = SunCalc.track(on: noon, latitude: lat, longitude: lon, calendar: calendar)
        let array = PanelArray(peakWatts: 1000, azimuth: 180, tilt: 0)
        XCTAssertNil(Shading.day(arrays: [array], track: track, correction: .none))

        // Dégagé : aucun créneau, aucune perte.
        let open = try XCTUnwrap(Shading.day(arrays: [array], track: track,
                                             correction: .init(shading: [array.id: profile([])])))
        XCTAssertTrue(open.spans.isEmpty)
        XCTAssertEqual(open.lostWh, 0, accuracy: 1e-6)

        let shaded = try XCTUnwrap(Shading.day(arrays: [array], track: track,
                                               correction: .init(shading: [array.id: profile([southWall])])))
        XCTAssertEqual(shaded.spans.count, 1)
        XCTAssertTrue(shaded.spans[0].contains(noon))
        XCTAssertGreaterThan(shaded.lostWh, 0.4 * shaded.clearSkyWh)
        // Le diffus reste : l'ombre ne coûte jamais tout.
        XCTAssertLessThan(shaded.lostWh, shaded.clearSkyWh * 0.86)
    }

    // MARK: - Calage

    /// Un jour mesuré qui vaut exactement `gain` fois le modèle ciel clair.
    private func day(_ key: String, gain: Double, array: PanelArray, level: (Int) -> Double = { _ in 50 },
                     override: (Int) -> Double? = { _ in nil }) -> DayCurves {
        var curves = DayCurves(day: key)
        let midnight = DayKey.date(from: key, in: calendar.timeZone)!
        for bucket in 0..<DayCurves.bucketCount {
            let date = midnight.addingTimeInterval(Double(bucket) * 300 + 150)
            let sun = SunCalc.compute(at: date, latitude: lat, longitude: lon, calendar: calendar)
            let model = SolarGeometry.clearSkyWatts(for: array, sunElevation: sun.elevation, sunAzimuth: sun.azimuth)
            curves.ingest(.init(solar: override(bucket / 12) ?? model * gain, home: 0, battery: 0, soc: level(bucket / 12)),
                          at: date, minuteOfDay: bucket * 5, maxDt: 600)
        }
        return curves
    }

    private func clouds(_ key: String, percent: Double) -> [SolarForecast.CloudCover] {
        let midnight = DayKey.date(from: key, in: calendar.timeZone)!
        return (0..<24).map { .init(hourStart: midnight.addingTimeInterval(Double($0) * 3600), percent: percent) }
    }

    private func estimate(_ days: [DayCurves], _ clouds: [SolarForecast.CloudCover], _ array: PanelArray) -> Double? {
        SolarGain.estimate(days: days, arrays: [array], latitude: lat, longitude: lon,
                           cloudCover: clouds, calendar: calendar)
    }

    func testGainIsRecoveredFromClearDays() throws {
        let array = PanelArray(peakWatts: 5400, azimuth: 155, tilt: 3)
        let gain = try XCTUnwrap(estimate([day("2026-12-05", gain: 1.27, array: array)],
                                          clouds("2026-12-05", percent: 0), array))
        XCTAssertEqual(gain, 1.27, accuracy: 0.01)
    }

    func testCurtailedHoursDoNotMoveTheGain() throws {
        let array = PanelArray(peakWatts: 5400, azimuth: 155, tilt: 3)
        // Batterie pleine de 14 h à 16 h : production bridée à 100 W.
        let measured = day("2026-12-05", gain: 1.27, array: array) { (14..<16).contains($0) ? 100 : nil }
        let gain = try XCTUnwrap(estimate([measured], clouds("2026-12-05", percent: 0), array))
        XCTAssertEqual(gain, 1.27, accuracy: 0.02)
    }

    /// Batterie pleine dès 11 h : l'essentiel de la journée est bridé.
    func testFullBatteryHoursAreIgnored() throws {
        let array = PanelArray(peakWatts: 5400, azimuth: 155, tilt: 3)
        let measured = ["2026-12-05", "2026-12-06"].map {
            day($0, gain: 1.27, array: array, level: { $0 >= 11 ? 100 : 60 }) { $0 >= 11 ? 100 : nil }
        }
        let cover = clouds("2026-12-05", percent: 0) + clouds("2026-12-06", percent: 0)
        XCTAssertEqual(try XCTUnwrap(estimate(measured, cover, array)), 1.27, accuracy: 0.02)
    }

    func testNoGainWithoutClearSky() {
        let array = PanelArray(peakWatts: 5400, azimuth: 155, tilt: 3)
        let measured = [day("2026-12-05", gain: 0.3, array: array)]
        XCTAssertNil(estimate(measured, clouds("2026-12-05", percent: 80), array))
        XCTAssertNil(estimate(measured, [], array))
        XCTAssertNil(estimate([], clouds("2026-12-05", percent: 0), array))
    }

    func testGainIsBounded() {
        let array = PanelArray(peakWatts: 500, azimuth: 180, tilt: 3)
        XCTAssertEqual(estimate([day("2026-12-05", gain: 6, array: array)],
                                clouds("2026-12-05", percent: 0), array), SolarGain.bounds.upperBound)
    }

    func testForecastAppliesGain() {
        let array = PanelArray(peakWatts: 1000)
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12))!
        let cover = [SolarForecast.CloudCover(hourStart: start, percent: 0)]
        func watts(_ correction: SolarCorrection) -> Double {
            SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon, from: start,
                                hours: 1, cloudCover: cover, correction: correction)[0].watts
        }
        XCTAssertEqual(watts(.init(gain: 1.2)), watts(.none) * 1.2, accuracy: 1e-9)
    }

    /// Les réglages enregistrés avant l'emplacement des panneaux restent lisibles.
    func testArraysWithoutPlacementStillDecode() {
        let json = #"[{"id":"44A3CA99-10C5-4E15-B1F9-A53BF5951CAB","tilt":3,"azimuth":155,"peakWatts":5400,"name":""}]"#
        let arrays = PanelArrayStore.decode(json)
        XCTAssertEqual(arrays.count, 1)
        XCTAssertNil(arrays[0].placement)
        var placed = arrays[0]
        placed.placement = .init(latitude: 1, longitude: 2, height: 6)
        XCTAssertEqual(PanelArrayStore.decode(PanelArrayStore.encode([placed])), [placed])
    }
}
