import XCTest
@testable import ZendureCore

final class DayKeyTests: XCTestCase {
    private let paris = TimeZone(identifier: "Europe/Paris")!
    private let utc = TimeZone(identifier: "UTC")!

    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    /// 2026-03-29 has 23 hours in Paris: both ends of the day keep its key,
    /// and the key parses back to local midnight (still +01:00).
    func testShortDstDayInParis() {
        XCTAssertEqual(DayKey.string(from: instant("2026-03-28T23:00:00Z"), in: paris), "2026-03-29")
        XCTAssertEqual(DayKey.string(from: instant("2026-03-29T21:59:59Z"), in: paris), "2026-03-29")
        XCTAssertEqual(DayKey.string(from: instant("2026-03-29T22:00:00Z"), in: paris), "2026-03-30")
        XCTAssertEqual(DayKey.date(from: "2026-03-29", in: paris), instant("2026-03-28T23:00:00Z"))
        XCTAssertEqual(DayKey.date(from: "2026-03-30", in: paris), instant("2026-03-29T22:00:00Z"))
    }

    /// 2026-10-25 has 25 hours in Paris.
    func testLongDstDayInParis() {
        let start = DayKey.date(from: "2026-10-25", in: paris)!
        let next = DayKey.date(from: "2026-10-26", in: paris)!
        XCTAssertEqual(next.timeIntervalSince(start), 25 * 3600)
        XCTAssertEqual(DayKey.string(from: next.addingTimeInterval(-1), in: paris), "2026-10-25")
    }

    /// The same instant is a different day in UTC and in Paris: the zone is
    /// honoured, and each zone gets its own cached formatter.
    func testTimeZoneIsExplicit() {
        let lateEvening = instant("2026-06-21T22:30:00Z")
        XCTAssertEqual(DayKey.string(from: lateEvening, in: utc), "2026-06-21")
        XCTAssertEqual(DayKey.string(from: lateEvening, in: paris), "2026-06-22")
    }

    /// POSIX locale and gregorian calendar, whatever the user's settings:
    /// a buddhist or Arabic-digit formatter would write another key.
    func testFormatterIsPosixGregorian() {
        let formatter = DayKey.formatter(for: paris)
        XCTAssertEqual(formatter.locale.identifier, "en_US_POSIX")
        XCTAssertEqual(formatter.calendar.identifier, .gregorian)
        XCTAssertEqual(formatter.dateFormat, "yyyy-MM-dd")
        XCTAssertEqual(DayKey.string(from: instant("2026-06-21T12:00:00Z"), in: utc), "2026-06-21")
    }

    func testMalformedKeyIsNil() {
        XCTAssertNil(DayKey.date(from: "21/06/2026", in: utc))
        XCTAssertNil(DayKey.date(from: "", in: utc))
    }
}
