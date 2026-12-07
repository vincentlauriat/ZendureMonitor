import XCTest
import ZendureCore

final class BatteryPackTests: XCTestCase {

    func testKnownPackTypes() {
        XCTAssertEqual(BatteryPack.capacityWh(packType: 350), 2400)
        XCTAssertEqual(BatteryPack.capacityWh(packType: 500), 2880)
        XCTAssertNil(BatteryPack.capacityWh(packType: 400))
        XCTAssertNil(BatteryPack.capacityWh(packType: nil))
    }

    func testTwoSolarFlow2400ProWithAB3000L() {
        XCTAssertEqual(BatteryPack.totalCapacityWh(packTypes: [500, 350, 500, 350]), 10_560)
    }

    func testUnknownPackHidesTotal() {
        XCTAssertNil(BatteryPack.totalCapacityWh(packTypes: [500, 350, 999]))
        XCTAssertNil(BatteryPack.totalCapacityWh(packTypes: [500, nil]))
        XCTAssertNil(BatteryPack.totalCapacityWh(packTypes: []))
    }

    func testStoredEnergy() {
        XCTAssertEqual(BatteryPack.storedWh(percent: 78, capacityWh: 10_560), 8236.8, accuracy: 0.001)
        XCTAssertEqual(BatteryPack.storedWh(percent: 120, capacityWh: 2400), 2400)
    }
}
