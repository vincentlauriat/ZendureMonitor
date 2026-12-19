import XCTest
import ZendureCore

final class SunTimelineTests: XCTestCase {
    private var paris: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Mesures de 8 h à 18 h : solaire 1000 W, maison 300 W dont réseau 50 W, décharge 120 W.
    private func measured(_ day: Int) -> DayCurves {
        var curves = DayCurves(day: "2026-12-\(day)")
        for bucket in (8 * 12)..<(18 * 12) {
            curves.ingest(.init(solar: 1000, home: 300, battery: 120, soc: 64, gridToHome: 50),
                          at: date(day, 0).addingTimeInterval(Double(bucket) * 300), minuteOfDay: bucket * 5, maxDt: 600)
        }
        return curves
    }

    private func timeline(steps: [EnergyForecast.Step] = [], solar: [SolarForecast.Point] = []) -> SunTimeline {
        let now = date(19, 14, 7)
        return SunTimeline(now: now, window: SunTimeline.window(now: now, selected: nil, calendar: paris),
                           days: [measured(18), measured(19)], steps: steps, solarForecast: solar, calendar: paris)
    }

    func testThePastReplaysMeasurements() {
        let moment = timeline().moment(at: date(18, 13, 15))
        XCTAssertEqual(moment.source, .measured)
        XCTAssertEqual(moment.solar, 1000)
        XCTAssertEqual(moment.home, 300)
        XCTAssertEqual(moment.battery, 120)
        XCTAssertEqual(moment.level, 64)
        XCTAssertEqual(moment.grid, 50)
    }

    func testGapsStayGaps() {
        let line = timeline()
        // Nuit sans mesure, puis jour jamais mesuré.
        for gap in [date(18, 3), date(17, 16)] {
            let moment = line.moment(at: gap)
            XCTAssertEqual(moment.source, .missing)
            XCTAssertNil(moment.solar)
            XCTAssertNil(moment.home)
        }
        XCTAssertNil(line.samples.first { $0.date == date(18, 3) }?.solar)
    }

    func testTheFuturePlaysTheProjection() {
        let start = date(19, 14)
        let step = EnergyForecast.Step(date: start.addingTimeInterval(900), batteryWatts: -400, level: 71,
                                       gridWatts: 0, homeWatts: 250, solarWatts: 650)
        let line = timeline(steps: [step], solar: [.init(date: start.addingTimeInterval(1800), watts: 600)])
        let simulated = line.moment(at: date(19, 14, 20))
        XCTAssertEqual(simulated.source, .forecast)
        XCTAssertEqual(simulated.solar, 650)
        XCTAssertEqual(simulated.battery, -400)
        // Au-delà de la simulation : le soleil seul, rien d'inventé pour la maison.
        let sunOnly = line.moment(at: date(19, 14, 35))
        XCTAssertEqual(sunOnly.source, .forecast)
        XCTAssertEqual(sunOnly.solar, 600)
        XCTAssertNil(sunOnly.home)
        XCTAssertEqual(line.moment(at: date(20, 14)).source, .missing)
    }

    func testWindowFollowsAnOlderDay() {
        let now = date(19, 14, 7)
        let recent = SunTimeline.window(now: now, selected: date(18, 9), calendar: paris)
        XCTAssertEqual(recent.lowerBound, date(17, 14))
        XCTAssertEqual(recent.upperBound, date(21, 14))
        let older = SunTimeline.window(now: now, selected: date(5, 12), calendar: paris)
        XCTAssertEqual(older.lowerBound, date(4, 0))
        XCTAssertEqual(older.upperBound, date(7, 0))
        XCTAssertEqual(SunTimeline.dayKeys(in: recent, now: now, calendar: paris),
                       ["2026-12-17", "2026-12-18", "2026-12-19"])
    }

    func testSamplesMarkTheForecast() {
        let line = timeline(solar: [.init(date: date(19, 14, 15), watts: 600)])
        XCTAssertEqual(line.samples.count, 384)
        XCTAssertEqual(line.samples.first { $0.date == date(19, 14) }?.isForecast, false)
        let next = line.samples.first { $0.date == date(19, 14, 15) }
        XCTAssertEqual(next?.isForecast, true)
        XCTAssertEqual(next?.solar, 600)
        XCTAssertEqual(line.peak, 1000)
    }

    // MARK: - Ombrage du quartier

    func testShadingNeedsAPlacement() {
        // Un bâtiment de 10 m, de 10 à 20 m au sud des panneaux.
        let lat = 45.0, lon = 5.0
        func point(_ east: Double, _ north: Double) -> SunRoadBuilding.GeoPoint {
            let c = GeoProjection.coordinate(east: east, north: north, originLat: lat, originLon: lon)
            return .init(lat: c.lat, lon: c.lon)
        }
        let building = SunRoadBuilding(points: [point(-10, -10), point(10, -10), point(10, -20), point(-10, -20)],
                                       height: 10)
        let district = SunRoadNeighborhood(buildings: [building], roads: [])
        var array = PanelArray(peakWatts: 200)
        XCTAssertTrue(SunSite.shading(arrays: [array], district: district).isEmpty)
        array.placement = .init(latitude: lat, longitude: lon, height: 0)
        let profile = SunSite.shading(arrays: [array], district: district)[array.id]
        XCTAssertEqual(profile?.shadedFraction(sunElevation: 30, sunAzimuth: 180), 1)
        XCTAssertEqual(profile?.shadedFraction(sunElevation: 60, sunAzimuth: 180), 0)
        XCTAssertTrue(SunSite.shading(arrays: [array], district: nil).isEmpty)
    }
}
