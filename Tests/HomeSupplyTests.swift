import XCTest
import ZendureCore

final class HomeSupplyTests: XCTestCase {
    func testGridDrawWinsOverBattery() {
        XCTAssertEqual(HomeSupply(ctTotal: 300, gridIn: 0, batteryDischarge: 400), .grid)
    }

    func testGridDrawIgnoresTheSolarFlowsOwnACCharge() {
        // 600 W au compteur dont 580 W de charge secteur : la maison seule tire 20 W.
        XCTAssertEqual(HomeSupply(ctTotal: 600, gridIn: 580, batteryDischarge: 0), .surplus)
    }

    func testBatteryCoveringTheHouseIsBattery() {
        XCTAssertEqual(HomeSupply(ctTotal: 10, gridIn: 0, batteryDischarge: 350), .battery)
    }

    func testSurplusWhenChargingOrExporting() {
        XCTAssertEqual(HomeSupply(ctTotal: 0, gridIn: 0, batteryDischarge: 0), .surplus)
        XCTAssertEqual(HomeSupply(ctTotal: -250, gridIn: 0, batteryDischarge: 0), .surplus)
    }

    func testThresholds() {
        XCTAssertEqual(HomeSupply(ctTotal: 50, gridIn: 0, batteryDischarge: 20), .surplus)
        XCTAssertEqual(HomeSupply(ctTotal: 51, gridIn: 0, batteryDischarge: 0), .grid)
        XCTAssertEqual(HomeSupply(ctTotal: 0, gridIn: 0, batteryDischarge: 21), .battery)
    }
}
