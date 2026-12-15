import XCTest
import ZendureCore

final class TariffTests: XCTestCase {
    private let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func paris(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private let night = Tariff.TimeRange(start: (22, 0), end: (6, 0))
    private var offPeak: Tariff { Tariff(peakPrice: 0.25, offPeakPrice: 0.15, offPeakRanges: [night]) }

    /// Une journée de pas d'un quart d'heure à puissance constante, de minuit à minuit.
    private func day(_ year: Int, _ month: Int, _ day: Int, watts: Double) -> [(date: Date, watts: Double)] {
        let start = paris(year, month, day, 0)
        let end = paris.date(byAdding: .day, value: 1, to: start)!
        return stride(from: start.timeIntervalSince1970, to: end.timeIntervalSince1970, by: 900).map {
            (Date(timeIntervalSince1970: $0), watts)
        }
    }

    func testSinglePriceIsConstant() {
        let tariff = Tariff.single(0.20)
        XCTAssertFalse(tariff.hasOffPeak)
        XCTAssertEqual(tariff.price(at: paris(2027, 1, 15, 3), calendar: paris), 0.20)
        XCTAssertEqual(tariff.cost([(paris(2027, 1, 15, 3), 2000)], calendar: paris), 0.5 * 0.20, accuracy: 1e-9)
    }

    func testMidnightCrossingRange() {
        XCTAssertEqual(offPeak.price(at: paris(2027, 1, 15, 23), calendar: paris), 0.15)
        XCTAssertEqual(offPeak.price(at: paris(2027, 1, 15, 0, 30), calendar: paris), 0.15)
        XCTAssertEqual(offPeak.price(at: paris(2027, 1, 15, 5, 59), calendar: paris), 0.15)
        XCTAssertEqual(offPeak.price(at: paris(2027, 1, 15, 12), calendar: paris), 0.25)
        XCTAssertEqual(offPeak.price(at: paris(2027, 1, 15, 21, 59), calendar: paris), 0.25)
    }

    func testBoundariesStartInclusiveEndExclusive() {
        XCTAssertTrue(offPeak.isOffPeak(at: paris(2027, 1, 15, 22, 0), calendar: paris))
        XCTAssertFalse(offPeak.isOffPeak(at: paris(2027, 1, 15, 6, 0), calendar: paris))
        let day = Tariff.TimeRange(start: (12, 0), end: (14, 0))
        XCTAssertTrue(day.contains(minuteOfDay: 12 * 60))
        XCTAssertTrue(day.contains(minuteOfDay: 14 * 60 - 1))
        XCTAssertFalse(day.contains(minuteOfDay: 14 * 60))
    }

    func testEmptyRangeIsNotOffPeak() {
        let tariff = Tariff(peakPrice: 0.25, offPeakPrice: 0.15,
                            offPeakRanges: [.init(start: (8, 0), end: (8, 0))])
        XCTAssertFalse(tariff.hasOffPeak)
        XCTAssertEqual(tariff.price(at: paris(2027, 1, 15, 8), calendar: paris), 0.25)
    }

    func testTwoRanges() {
        let tariff = Tariff(peakPrice: 0.25, offPeakPrice: 0.15, offPeakRanges: [
            .init(start: (1, 30), end: (7, 30)), .init(start: (12, 30), end: (14, 30)),
        ])
        XCTAssertEqual(tariff.price(at: paris(2027, 1, 15, 2), calendar: paris), 0.15)
        XCTAssertEqual(tariff.price(at: paris(2027, 1, 15, 13), calendar: paris), 0.15)
        XCTAssertEqual(tariff.price(at: paris(2027, 1, 15, 10), calendar: paris), 0.25)
        // 1 kW toute la journée : 8 h creuses, 16 h pleines.
        XCTAssertEqual(tariff.cost(day(2027, 1, 15, watts: 1000), calendar: paris),
                       8 * 0.15 + 16 * 0.25, accuracy: 1e-9)
    }

    /// Plage murale 22:00–06:00 : 7 h réelles au passage à l'heure d'été
    /// (28 mars 2027), 9 h au retour à l'heure d'hiver (31 octobre 2027).
    func testDaylightSavingDaysUseWallClock() {
        // Jour de printemps : 23 h, dont 22:00–24:00 (2 h) et 00:00–06:00 (5 h réelles).
        XCTAssertEqual(offPeak.cost(day(2027, 3, 28, watts: 1000), calendar: paris),
                       7 * 0.15 + 16 * 0.25, accuracy: 1e-9)
        // Jour d'automne : 25 h, dont 00:00–06:00 (7 h réelles) et 22:00–24:00 (2 h).
        XCTAssertEqual(offPeak.cost(day(2027, 10, 31, watts: 1000), calendar: paris),
                       9 * 0.15 + 16 * 0.25, accuracy: 1e-9)
    }

    /// Une plage qui commence au milieu d'un pas : le pas est partagé à la minute.
    func testCostSplitsStepAtBoundary() {
        let tariff = Tariff(peakPrice: 0.30, offPeakPrice: 0.10,
                            offPeakRanges: [.init(start: (22, 10), end: (6, 0))])
        let cost = tariff.cost([(paris(2027, 1, 15, 22), 6000)], calendar: paris)
        // 10 min pleines + 5 min creuses à 6 kW.
        XCTAssertEqual(cost, 6 * (10.0 / 60) * 0.30 + 6 * (5.0 / 60) * 0.10, accuracy: 1e-9)
    }
}
