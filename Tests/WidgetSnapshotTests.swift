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
        XCTAssertNil(snapshot.homeHistory)
        XCTAssertNil(snapshot.kwhPrice)
        XCTAssertNil(snapshot.co2GramsPerKWh)
    }

    func testRoundTripKeepsNewFields() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(WidgetSnapshot.sample)
        let decoded = try decoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(decoded.homeHistory, WidgetSnapshot.sample.homeHistory)
        XCTAssertEqual(decoded.kwhPrice, 0.20)
        XCTAssertEqual(decoded.co2GramsPerKWh, 55)
    }
}
