import XCTest
import ZendureCore

final class WidgetSnapshotTests: XCTestCase {
    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Un snapshot écrit avant l'ajout des champs optionnels doit rester lisible.
    func testDecodesLegacyJSONWithoutNewFields() throws {
        let json = """
        {"capturedAt":"2026-08-06T10:00:00Z","solarInputPower":500,"electricLevel":64,
         "outputHomePower":300,"batteryFlow":200,"energyTodayWh":2000,
         "solarHistory":[100,200],"dailyEnergy":[{"day":"2026-08-05","wh":1500}]}
        """
        let snapshot = try decoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.solarInputPower, 500)
        XCTAssertEqual(snapshot.dailyEnergy?.count, 1)
        XCTAssertNil(snapshot.todaySolarHourly)
        XCTAssertNil(snapshot.todayHomeHourly)
        XCTAssertNil(snapshot.kwhPrice)
        XCTAssertNil(snapshot.co2GramsPerKWh)
    }

    func testRoundTripKeepsNewFields() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(WidgetSnapshot.sample)
        let decoded = try decoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(decoded.todaySolarHourly, WidgetSnapshot.sample.todaySolarHourly)
        XCTAssertEqual(decoded.todayHomeHourly, WidgetSnapshot.sample.todayHomeHourly)
        XCTAssertEqual(decoded.kwhPrice, 0.20)
        XCTAssertEqual(decoded.co2GramsPerKWh, 55)
    }

    /// Moyennes horaires : 12 tranches de 5 min par heure, trou = nil.
    func testHourlyMeansAverageSamplesAndKeepGaps() {
        var curves = DayCurves(day: "2026-12-03")
        let start = Date(timeIntervalSince1970: 0)
        curves.ingest(.init(solar: 100, home: 300, battery: 0, soc: nil, gridToHome: nil),
                      at: start, minuteOfDay: 10 * 60, maxDt: 60)
        curves.ingest(.init(solar: 300, home: 500, battery: 0, soc: nil, gridToHome: nil),
                      at: start.addingTimeInterval(30), minuteOfDay: 10 * 60 + 55, maxDt: 60)
        let solar = curves.solar.hourlyMeans
        XCTAssertEqual(solar.count, 24)
        XCTAssertEqual(solar[10], 200)
        XCTAssertNil(solar[9])
        XCTAssertNil(solar[11])
        XCTAssertEqual(curves.home.hourlyMeans[10], 400)
    }
}
