import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Périodes et lecture au toucher de Mesures.
@MainActor
final class MeasuresTests: XCTestCase {
    private func date(_ key: String, hour: Double = 12) -> Date {
        DayKey.date(from: key)!.addingTimeInterval(hour * 3600)
    }

    func testRangeStopsAtToday() {
        let now = date("2026-12-23")
        let year = MeasuresRange(period: .year, anchor: now, now: now)
        XCTAssertEqual(year.days.first, "2026-01-01")
        XCTAssertEqual(year.days.last, "2026-12-23")
        XCTAssertFalse(year.canMoveForward)
        XCTAssertFalse(year.isToday)
        XCTAssertTrue(MeasuresRange(period: .day, anchor: now, now: now).isToday)

        let past = MeasuresRange(period: .year, anchor: date("2025-12-28"), now: now)
        XCTAssertTrue(past.canMoveForward)
        // 28 décembre 2026 n'est pas encore là : la période s'arrête à maintenant.
        XCTAssertEqual(past.shifted(by: 1), now)
    }

    /// Rouverte le lendemain, l'app passe à aujourd'hui ; un jour choisi reste.
    func testScreenFollowsTheNewDay() {
        let now = date("2026-12-23", hour: 8)
        XCTAssertEqual(MeasuresRange.following(date("2026-12-22"), previousToday: "2026-12-22", now: now), now)
        let chosen = date("2026-12-10")
        XCTAssertEqual(MeasuresRange.following(chosen, previousToday: "2026-12-22", now: now), chosen)
    }

    func testForecastShowsBeforeTheFirstMeasure() async throws {
        let (_, model) = await ProjectionsModelTests.demoModels()
        let forecast = try XCTUnwrap(model.result?.today)
        let day = DayKey.string(from: forecast.now)
        XCTAssertEqual(DayCards(day: day, curves: nil, forecast: forecast, touch: TouchedTime()).cards.count, 1)
        XCTAssertTrue(DayCards(day: day, curves: nil, touch: TouchedTime()).cards.isEmpty)
    }

    func testReadoutJoinsMeasureAndForecast() {
        let midnight = DayKey.date(from: "2026-12-22")!
        var values = [Double?](repeating: nil, count: DayCurves.bucketCount)
        values[120] = 1.84
        let chart = DayCurveChart(day: "2026-12-22", title: "Solaire", values: values, unit: .kilowatts, color: .orange,
                                  forecast: [ChartPoint(date: midnight.addingTimeInterval(10 * 3600), value: 2),
                                             ChartPoint(date: midnight.addingTimeInterval(14 * 3600), value: 0.5)],
                                  touch: TouchedTime())
        func readout(_ hour: Double) -> String {
            chart.readout(at: midnight.addingTimeInterval(hour * 3600), axis: DayAxis(day: "2026-12-22"))
        }
        XCTAssertEqual(readout(10), "10:00 · \(Format.watts(1840)) · prévu \(Format.watts(2000))")
        XCTAssertEqual(readout(14), "14:00 · prévu \(Format.watts(500))")
        XCTAssertEqual(readout(3), "03:00 · —")
    }

    /// 25 October 2026 lasts 25 hours in Paris: at 14:00 on the clock, 15
    /// hours after midnight, the readout is the value measured at 14:00.
    func testReadoutFollowsTheClockOnClockChangeDays() {
        let axis = DayAxis(day: "2026-10-25", timeZone: TimeZone(identifier: "Europe/Paris")!)
        var values = [Double?](repeating: nil, count: DayCurves.bucketCount)
        values[14 * 12] = 1.84
        let chart = DayCurveChart(day: "2026-10-25", title: "Solaire", values: values, unit: .kilowatts, color: .orange,
                                  touch: TouchedTime())
        XCTAssertTrue(chart.readout(at: axis.midnight.addingTimeInterval(15 * 3600), axis: axis)
            .hasSuffix("· \(Format.watts(1840))"))
        XCTAssertTrue(chart.readout(at: axis.midnight.addingTimeInterval(14 * 3600), axis: axis).hasSuffix("· —"))
    }

    func testLevelReadoutAddsStoredEnergy() {
        let midnight = DayKey.date(from: "2026-12-22")!
        let chart = DayCurveChart(day: "2026-12-22", title: "Niveau", values: [50], unit: .percent, color: .green,
                                  capacityWh: 9600, touch: TouchedTime())
        XCTAssertEqual(chart.readout(at: midnight, axis: DayAxis(day: "2026-12-22")), "00:00 · 50 % · \(Format.kilowattHours(4800))")
    }

    func testTouchFallsOnItsFiveMinuteSlot() {
        let midnight = DayKey.date(from: "2026-12-22")!
        let domain = midnight...midnight.addingTimeInterval(24 * 3600)
        XCTAssertEqual(DayCurveChart.clamp(midnight.addingTimeInterval(3 * 3600 + 299), to: domain),
                       midnight.addingTimeInterval(3 * 3600))
        XCTAssertNil(DayCurveChart.clamp(midnight.addingTimeInterval(-1), to: domain))
    }

    func testPartialDayNote() {
        XCTAssertNil(MeasuresContent.partialNote(MeasuredShare(measuredSlots: 280, expectedSlots: 288)))
        XCTAssertEqual(MeasuresContent.partialNote(MeasuredShare(measuredSlots: 168, expectedSlots: 288)),
                       "Mesuré 14 h 00 sur 24 h 00 : les totaux de ce jour sont incomplets.")
    }

    func testCoverage() {
        var summary = PeriodSummary()
        summary.elapsedDays = 23
        summary.measuredDays = 22
        XCTAssertEqual(MeasuresContent.coverage(summary), "22 jours mesurés sur 23")
        summary.partialDays = 2
        XCTAssertEqual(MeasuresContent.coverage(summary), "22 jours mesurés sur 23, dont 2 partiels")
    }

    /// La démonstration s'arrête à maintenant : le mesuré ne dépasse pas la prévision.
    func testDemoDayStopsNow() throws {
        let now = date("2026-12-23", hour: 11)
        let today = try XCTUnwrap(DemoData.measuredDay("2026-12-23", now: now))
        XCTAssertEqual(today.home.means.lastIndex { $0 != nil }, 11 * 12 - 1)
        XCTAssertEqual(DemoData.measuredDay("2026-12-22", now: now)?.home.means.compactMap { $0 }.count, DayCurves.bucketCount)
        XCTAssertNil(DemoData.measuredDay("2026-12-24", now: now))
    }

    func testForecastNote() async {
        let (_, model) = await ProjectionsModelTests.demoModels()
        XCTAssertNil(MeasuresScreen.note(model))
        XCTAssertEqual(MeasuresScreen.note(ProjectionsModel()), "Calcul de la prévision…")
    }
}
