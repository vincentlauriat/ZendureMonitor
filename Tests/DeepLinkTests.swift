import XCTest
import ZendureCore

final class DeepLinkTests: XCTestCase {
    private func parse(_ string: String) -> DeepLink? {
        DeepLink.parse(URL(string: string)!)
    }

    func testDestinations() {
        XCTAssertEqual(parse("zendure-monitor://dashboard"), .dashboard)
        XCTAssertEqual(parse("zendure-monitor://history"), .history(day: nil))
        XCTAssertEqual(parse("zendure-monitor://sunroad"), .sunroad)
    }

    func testHistoryDay() {
        XCTAssertEqual(parse("zendure-monitor://history/day?date=2026-11-28"), .history(day: "2026-11-28"))
        XCTAssertEqual(parse("zendure-monitor://history/day?date=2024-02-29"), .history(day: "2024-02-29"))
    }

    func testInvalidOrMissingDateStillOpensHistory() {
        XCTAssertEqual(parse("zendure-monitor://history/day"), .history(day: nil))
        XCTAssertEqual(parse("zendure-monitor://history/day?date=2026-02-30"), .history(day: nil))
        XCTAssertEqual(parse("zendure-monitor://history/day?date=28-11-2026"), .history(day: nil))
        XCTAssertEqual(parse("zendure-monitor://history/day?date=2026-1-5"), .history(day: nil))
        XCTAssertEqual(parse("zendure-monitor://history/day?date=abc"), .history(day: nil))
    }

    func testCaseAndTrailingSlashAreTolerated() {
        XCTAssertEqual(parse("Zendure-Monitor://Dashboard/"), .dashboard)
        XCTAssertEqual(parse("zendure-monitor://HISTORY/Day/?date=2026-01-01"), .history(day: "2026-01-01"))
    }

    func testRejectsOtherSchemesAndUnknownDestinations() {
        XCTAssertNil(parse("https://dashboard"))
        XCTAssertNil(parse("zendure-monitor://settings"))
        XCTAssertNil(parse("zendure-monitor://history/week"))
        XCTAssertNil(parse("zendure-monitor://dashboard/extra"))
        XCTAssertNil(parse("zendure-monitor:dashboard"))
    }
}

final class EnergyCSVTests: XCTestCase {
    func testEmptyHistoryHasHeaderOnly() {
        XCTAssertEqual(EnergyCSV.daily([]), "date,wh\n")
    }

    func testRowsAreRoundedWattHours() {
        let csv = EnergyCSV.daily([("2026-11-30", 2526.4), ("2026-12-01", 999.5), ("2026-12-02", 0)])
        XCTAssertEqual(csv, "date,wh\n2026-11-30,2526\n2026-12-01,1000\n2026-12-02,0\n")
    }
}
