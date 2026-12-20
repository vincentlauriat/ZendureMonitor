import XCTest
@testable import ZendureCore

/// `/now` du collecteur : le JSON produit par `now_payload` (Python) se décode tel quel.
final class CollectorNowTests: XCTestCase {
    /// Sortie réelle de `now_payload` : 800 W solaires, 200 W en charge,
    /// 600 W sortis dont 150 W repartent au réseau (CT = −150).
    private let json = #"""
    {"ts": 1000, "age": 12, "solar": 800.0, "home": 450.0, "battery": -200.0, "soc": 64.0, "gridToHome": 0.0, "ct": -150, "outputHome": 600.0, "gridIn": 0.0, "packs": 2, "devices": [{"solar": 800.0, "outputHome": 600.0, "gridIn": 0.0, "packIn": 0.0, "packOut": 200.0, "soc": 64.0, "packs": 2}], "lastError": null}
    """#

    func testDecodesCollectorPayload() throws {
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(json.utf8))
        XCTAssertEqual(now.ts, 1000)
        XCTAssertEqual(now.age, 12)
        XCTAssertEqual(now.home, 450)
        XCTAssertEqual(now.battery, -200)
        XCTAssertEqual(now.ct, -150)
        XCTAssertEqual(now.devices.count, 1)
        XCTAssertEqual(now.devices[0].packs, 2)
        XCTAssertNil(now.lastError)
        XCTAssertEqual(try XCTUnwrap(now.exportToGrid), 150, accuracy: 0.001)
    }

    func testHomeMatchesEnergyMath() throws {
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(json.utf8))
        XCTAssertEqual(now.home, EnergyMath.homeTotal(ctTotal: -150, gridIn: 0, outputHome: 600))
    }

    func testMissingMeterLeavesGridUnknown() throws {
        let noMeter = json.replacingOccurrences(of: #""gridToHome": 0.0, "ct": -150"#,
                                                with: #""gridToHome": null, "ct": null"#)
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(noMeter.utf8))
        XCTAssertNil(now.ct)
        XCTAssertNil(now.gridToHome)
        XCTAssertNil(now.exportToGrid)
    }
}
