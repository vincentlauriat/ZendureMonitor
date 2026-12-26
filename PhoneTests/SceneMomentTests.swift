import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

final class SceneMomentTests: XCTestCase {
    private func moment(solar: Double? = nil, home: Double? = nil, battery: Double? = nil, grid: Double? = nil,
                        export: Double? = nil) -> SceneMoment {
        SceneMoment(date: .now, kind: .live, solar: solar, home: home, battery: battery, grid: grid, export: export)
    }

    private func flows(_ moment: SceneMoment) -> [SceneMoment.Link: Double] {
        Dictionary(uniqueKeysWithValues: moment.flows.map { ($0.link, $0.watts) })
    }

    func testSunFeedsTheHomeAndTheBattery() {
        let day = moment(solar: 1800, home: 500, battery: -1300, grid: 0)
        XCTAssertEqual(flows(day), [.solarToHome: 500, .solarToBattery: 1300])
        XCTAssertEqual(day.headline, "Le soleil charge la batterie")
    }

    func testNightDrawsOnTheBatteryThenTheGrid() {
        XCTAssertEqual(flows(moment(solar: 0, home: 700, battery: 600, grid: 100)), [.batteryToHome: 600, .gridToHome: 100])
        XCTAssertEqual(moment(solar: 0, home: 700, battery: 100, grid: 600).headline, "Le réseau alimente la maison")
    }

    /// Heures creuses : la charge que le soleil n'explique pas vient du réseau.
    func testChargingWithoutSunComesFromTheGrid() {
        XCTAssertEqual(flows(moment(solar: 0, home: 0, battery: -900)), [.gridToBattery: 900])
    }

    /// À l'aube, 20 W de soleil ne cachent pas une charge sur secteur.
    func testHeadlineNamesTheLargerCharge() {
        XCTAssertEqual(moment(solar: 20, home: 0, battery: -1200).headline, "Le réseau charge la batterie")
    }

    @MainActor
    func testInterruptedReplayReturnsToNow() {
        let cursor = SceneCursor()
        cursor.play(Date().addingTimeInterval(-7200)...Date(), seconds: 10)
        cursor.date = Date().addingTimeInterval(-3600)
        cursor.leave()
        XCTAssertNil(cursor.date)
        XCTAssertFalse(cursor.isPlaying)
        // Une heure choisie au doigt, elle, reste.
        cursor.pick(Date())
        cursor.leave()
        XCTAssertNotNil(cursor.date)
    }

    /// Batterie pleine et limite de sortie : surplus et soutirage ensemble.
    func testSurplusDoesNotHideTheGrid() {
        var full = moment(solar: 2000, home: 1500, battery: 0, grid: 700)
        full.kind = .forecast
        full.surplus = 1200
        XCTAssertEqual(flows(full), [.solarToHome: 800, .gridToHome: 700])
        let spoken = EnergyScene.spoken(full, wholeHome: true)
        XCTAssertTrue(spoken.contains("du réseau 700 watts"), spoken)
        XCTAssertTrue(spoken.contains("surplus 1,2 kilowatt"), spoken)
    }

    func testExportLeavesForTheGrid() {
        XCTAssertEqual(flows(moment(solar: 1840, home: 520, battery: -1100, grid: 0, export: 220)),
                       [.solarToHome: 740, .solarToBattery: 1100, .homeToGrid: 220])
    }

    func testUnknownValuesDrawNothing() {
        XCTAssertTrue(moment().flows.isEmpty)
        XCTAssertEqual(moment().headline, "Pas de mesure")
        XCTAssertEqual(moment(solar: 0, home: 5, battery: 0, grid: 5).headline, "Tout est calme")
        XCTAssertTrue(EnergyScene.spoken(nil, wholeHome: true).contains("pas encore"))
    }

    /// Un trou dans les mesures, une courbe masquée : inconnus, pas zéro.
    func testMeasuredMomentKeepsGaps() throws {
        var curves = DayCurves(day: DayKey.string(from: Date()))
        curves.ingest(.init(solar: 900, home: 400, battery: -500, soc: 60, gridToHome: 0), at: Date(), minuteOfDay: 600, maxDt: 60)
        let day = MeasuredDay(curves: curves, hidden: [.solar])
        let moment = try XCTUnwrap(SceneMoment.measured(day, minute: 602, wholeHome: true))
        XCTAssertNil(moment.solar)
        // Charge d'origine inconnue : jamais attribuée au réseau.
        XCTAssertTrue(moment.flows.isEmpty)
        XCTAssertEqual(moment.headline, "La batterie se charge")
        XCTAssertEqual(moment.home, 400)
        XCTAssertEqual(moment.level, 60)
        XCTAssertNil(SceneMoment.measured(day, minute: 700, wholeHome: true))
        XCTAssertNil(SceneMoment.measured(day, minute: 602, wholeHome: false)?.grid)
    }

    @MainActor
    func testProjectedMomentFollowsTheSimulation() async throws {
        let (_, model) = await ProjectionsModelTests.demoModels()
        let outcome = try XCTUnwrap(model.pair?.scenario)
        let start = try XCTUnwrap(outcome.storage.levels.first)
        let first = try XCTUnwrap(SceneMoment.projected(outcome, at: start.date))
        XCTAssertEqual(first.level, start.value)
        let half = try XCTUnwrap(SceneMoment.projected(outcome, at: start.date.addingTimeInterval(450)))
        XCTAssertEqual(try XCTUnwrap(half.level), (start.value + outcome.storage.levels[1].value) / 2, accuracy: 0.001)
        // Au-delà de l'horizon : le dernier instant simulé.
        let end = try XCTUnwrap(SceneMoment.projected(outcome, at: .distantFuture))
        XCTAssertEqual(end.level, outcome.storage.levels.last?.value)
        XCTAssertEqual(end.date, outcome.storage.levels.last?.date)
    }

    func testSunRisesAndSets() {
        let paris = { (hour: Double) in
            var calendar = Calendar.current
            calendar.timeZone = .current
            return calendar.startOfDay(for: Date()).addingTimeInterval(hour * 3600)
        }
        let longitude = Double(TimeZone.current.secondsFromGMT()) / 240
        let noon = SceneSun(at: paris(12), latitude: 45, longitude: longitude), night = SceneSun(at: paris(0.5), latitude: 45, longitude: longitude)
        XCTAssertEqual(noon.progress ?? 0, 0.5, accuracy: 0.15)
        XCTAssertGreaterThan(noon.daylight, 0.9)
        XCTAssertNil(night.progress)
        XCTAssertEqual(night.daylight, 0)
    }

    /// Production mesurée avec une position supposée fausse : il fait jour.
    func testProducingPanelsMeanDaylight() {
        let midnight = Calendar.current.startOfDay(for: Date())
        let longitude = Double(TimeZone.current.secondsFromGMT()) / 240
        let sun = SceneSun(at: midnight, latitude: 45, longitude: longitude, solar: 400)
        XCTAssertNotNil(sun.progress)
        XCTAssertGreaterThan(sun.daylight, 0.5)
    }
}
