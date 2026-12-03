import XCTest
import ZendureCore

final class BatteryLevelTests: XCTestCase {
    func testLowIncludesFifteenPercentAndBelow() {
        XCTAssertEqual(BatteryLevel.severity(0), .low)
        XCTAssertEqual(BatteryLevel.severity(14), .low)
        XCTAssertEqual(BatteryLevel.severity(15), .low)
    }

    func testWarningStartsJustAboveFifteenAndStopsAtForty() {
        XCTAssertEqual(BatteryLevel.severity(15.5), .warning)
        XCTAssertEqual(BatteryLevel.severity(16), .warning)
        XCTAssertEqual(BatteryLevel.severity(39.9), .warning)
    }

    func testNormalFromFortyPercent() {
        XCTAssertEqual(BatteryLevel.severity(40), .normal)
        XCTAssertEqual(BatteryLevel.severity(76), .normal)
        XCTAssertEqual(BatteryLevel.severity(100), .normal)
    }
}
