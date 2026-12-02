import XCTest
import ZendureCore

final class SolarForecastTests: XCTestCase {

    private let lat = 43.7
    private let lon = 7.25
    private let array = PanelArray(peakWatts: 1800, azimuth: 180, tilt: 30)
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()

    private func date(_ hour: Int, _ minute: Int = 0, day: Int = 21) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    /// Nébulosité horaire constante sur une plage.
    private func hourly(_ cover: Double, from start: Date, hours: Int) -> [SolarForecast.CloudCover] {
        (0..<hours).map { SolarForecast.CloudCover(hourStart: start.addingTimeInterval(Double($0) * 3600), percent: cover) }
    }

    func testNightIsZero() {
        let start = date(0)
        let points = SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon,
                                         from: start, hours: 2,
                                         cloudCover: hourly(0, from: start, hours: 2))
        XCTAssertFalse(points.isEmpty)
        XCTAssertTrue(points.allSatisfy { $0.watts == 0 })
    }

    func testNoonClearSkyMatchesGeometry() {
        let start = date(13, 30)
        let points = SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon,
                                         from: start, hours: 1,
                                         cloudCover: hourly(0, from: date(13), hours: 2))
        let sun = SunCalc.compute(at: start, latitude: lat, longitude: lon, calendar: calendar)
        let expected = SolarGeometry.clearSkyWatts(for: [array], sunElevation: sun.elevation,
                                                   sunAzimuth: sun.azimuth)
        XCTAssertEqual(points.first!.watts, expected, accuracy: 1)
        XCTAssertGreaterThan(expected, 900)
    }

    func testOvercastScalesByCloudFactor() {
        let start = date(13)
        let clear = SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon,
                                        from: start, hours: 1, cloudCover: hourly(0, from: start, hours: 1))
        let overcast = SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon,
                                           from: start, hours: 1, cloudCover: hourly(100, from: start, hours: 1))
        XCTAssertEqual(overcast.first!.watts, clear.first!.watts * 0.25, accuracy: 0.5)
    }

    func testPointsStopWhereWeatherIsUnknown() {
        let start = date(10)
        // Météo connue 3 h seulement sur les 24 demandées.
        let points = SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon,
                                         from: start, hours: 24, stepMinutes: 15,
                                         cloudCover: hourly(20, from: start, hours: 3))
        XCTAssertEqual(points.count, 12)
        XCTAssertLessThan(points.last!.date, start.addingTimeInterval(3 * 3600))
    }

    func testEmptyInputsGiveNoForecast() {
        let start = date(10)
        XCTAssertTrue(SolarForecast.curve(calendar: calendar, arrays: [], latitude: lat, longitude: lon, from: start,
                                          hours: 2, cloudCover: hourly(0, from: start, hours: 2)).isEmpty)
        XCTAssertTrue(SolarForecast.curve(calendar: calendar, arrays: [array], latitude: lat, longitude: lon, from: start,
                                          hours: 2, cloudCover: []).isEmpty)
    }

    func testEnergyIsStepIntegral() {
        let start = date(0)
        let points = (0..<4).map { SolarForecast.Point(date: start.addingTimeInterval(Double($0) * 900), watts: 1000) }
        // 4 pas de 15 min à 1000 W = 1000 Wh.
        XCTAssertEqual(SolarForecast.energyWh(points), 1000, accuracy: 0.001)
        XCTAssertEqual(SolarForecast.energyWh([]), 0)
    }
}
