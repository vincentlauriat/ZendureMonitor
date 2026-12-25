import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

final class MeasureSourceTests: XCTestCase {
    private func collector() -> CollectorSource {
        CollectorSource(client: CollectorClient(server: "collector.test:8897", token: nil, session: StubProtocol.session()))
    }

    func testMissingDayIsNotAnError() async throws {
        StubProtocol.respond { _ in (404, "{}") }
        let day = try await collector().day("2026-06-15")
        XCTAssertNil(day)
        StubProtocol.respond { _ in (500, "{}") }
        do {
            _ = try await collector().day("2026-06-15")
            XCTFail("une panne n'est pas une journée vide")
        } catch { XCTAssertEqual(error as? CollectorClient.Failure, .http(500)) }
    }

    func testTotalsAreKeyedByDay() async throws {
        let rows = DemoData.totals(days: ["2026-06-14", "2026-06-15"])
        let json = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
        StubProtocol.respond { _ in (200, json) }
        let totals = try await collector().totals(from: "2026-06-14", to: "2026-06-15")
        XCTAssertEqual(totals.days["2026-06-15"], rows.last)
    }

    func testDemoCoversTheWholeRange() async throws {
        let totals = try await DemoSource().totals(from: "2026-06-29", to: "2026-07-02")
        XCTAssertEqual(totals.days.keys.sorted(), ["2026-06-29", "2026-06-30", "2026-07-01", "2026-07-02"])
    }

    @MainActor
    func testTotalsWithoutCurvesStillShowTheDay() {
        let totals = DayTotals(day: "2026-06-15", solarWh: 1000, homeWh: 500, chargedWh: 0, dischargedWh: 0,
                               gridToHomeWh: 0, homeSlots: 288, gridSamples: 0)
        let cards = DayCards(day: "2026-06-15", curves: DayCurves(day: "2026-06-15"), dayTotals: totals, touch: TouchedTime())
        XCTAssertTrue(cards.isMeasured)
        XCTAssertFalse(DayCards(day: "2026-06-15", curves: DayCurves(day: "2026-06-15"), touch: TouchedTime()).isMeasured)
    }
}
