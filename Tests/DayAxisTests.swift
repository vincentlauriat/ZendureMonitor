import XCTest
@testable import ZendureCore

final class DayAxisTests: XCTestCase {
    private let paris = TimeZone(identifier: "Europe/Paris")!
    /// Each bucket holds its own index.
    private let means: [Double?] = (0..<DayCurves.bucketCount).map(Double.init)

    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    /// Every slot must show the bucket of its own wall clock time.
    private func assertWallClock(_ axis: DayAxis, in zone: TimeZone, line: UInt = #line) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        for (slot, bucket) in axis.buckets.enumerated() {
            let time = calendar.dateComponents([.hour, .minute], from: axis.date(ofSlot: slot))
            XCTAssertEqual(bucket, (time.hour! * 60 + time.minute!) / DayCurves.bucketMinutes, "slot \(slot)", line: line)
        }
    }

    func testOrdinaryDay() {
        let axis = DayAxis(day: "2026-12-22", timeZone: paris)
        XCTAssertEqual(axis.buckets, Array(0..<DayCurves.bucketCount))
        XCTAssertEqual(axis.values(means), means)
        XCTAssertEqual(axis.hourMarks(every: 6), [0, 6, 12, 18, 24].map { axis.midnight.addingTimeInterval($0 * 3600) })
    }

    func testSpringDaySkipsTheMissingHour() {
        let axis = DayAxis(day: "2026-03-29", timeZone: paris)
        XCTAssertEqual(axis.buckets.count, 23 * 12)
        XCTAssertEqual(axis.domain.upperBound, instant("2026-03-29T22:00:00Z"))
        assertWallClock(axis, in: paris)
        // 14:00 on the clock is 12:00 UTC once summer time has begun.
        let slot = axis.slot(at: instant("2026-03-29T12:00:00Z"))!
        XCTAssertEqual(axis.values(means)[slot], 14 * 12)
        XCTAssertEqual(axis.hourMarks(every: 6)[1], instant("2026-03-29T04:00:00Z"))
    }

    func testAutumnDayShowsTheRepeatedHourTwice() {
        let axis = DayAxis(day: "2026-10-25", timeZone: paris)
        XCTAssertEqual(axis.buckets.count, 25 * 12)
        XCTAssertEqual(axis.domain.upperBound, instant("2026-10-25T23:00:00Z"))
        assertWallClock(axis, in: paris)
        XCTAssertEqual(axis.buckets.filter { $0 == 2 * 12 }.count, 2)
        XCTAssertEqual(axis.hourMarks(every: 2).count, 13)
        XCTAssertEqual(axis.hourMarks(every: 6)[1], instant("2026-10-25T05:00:00Z"))
    }

    /// Lord Howe Island shifts by 30 minutes only.
    func testHalfHourShift() {
        let zone = TimeZone(identifier: "Australia/Lord_Howe")!
        for (day, slots) in [("2026-04-05", 294), ("2026-10-04", 282)] {
            let axis = DayAxis(day: day, timeZone: zone)
            XCTAssertEqual(axis.buckets.count, slots)
            assertWallClock(axis, in: zone)
        }
    }

    /// Some zones change at midnight: the day starts at 01:00, or repeats 00:00–01:00.
    func testChangeAtMidnight() {
        for (name, day, slots) in [("Africa/Cairo", "2026-04-24", 276), ("America/Havana", "2026-03-08", 276),
                                   ("Atlantic/Azores", "2026-03-29", 276), ("Atlantic/Azores", "2026-10-25", 300)] {
            let zone = TimeZone(identifier: name)!
            let axis = DayAxis(day: day, timeZone: zone)
            XCTAssertEqual(axis.buckets.count, slots, name)
            assertWallClock(axis, in: zone)
        }
    }

    /// The Mac curves: 14:00 on 25 October is 15 hours (180 slots) after midnight.
    func testMacRunsFollowTheClock() {
        var solar = [Double?](repeating: nil, count: DayCurves.bucketCount)
        solar[14 * 12] = 1800
        let runs = DayCurvesView.runs(solar, on: DayAxis(day: "2026-10-25", timeZone: paris), scale: 1 / 1000)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].firstIndex { $0 != nil }, 180)
        XCTAssertEqual(runs[0][180]!, 1.8, accuracy: 0.001)
    }

    func testValueAtDate() {
        let axis = DayAxis(day: "2026-10-25", timeZone: paris)
        XCTAssertEqual(axis.value(at: axis.midnight.addingTimeInterval(15 * 3600), in: means), 14 * 12)
        XCTAssertNil(axis.value(at: axis.domain.upperBound, in: means))
        XCTAssertNil(axis.value(at: axis.midnight.addingTimeInterval(3600), in: [50]))
    }

    func testOutsideTheDayAndShortSeries() {
        let axis = DayAxis(day: "2026-12-22", timeZone: paris)
        XCTAssertNil(axis.slot(at: axis.midnight.addingTimeInterval(-1)))
        XCTAssertNil(axis.slot(at: axis.domain.upperBound))
        XCTAssertEqual(axis.values([50]).compactMap { $0 }, [50])
    }
}
