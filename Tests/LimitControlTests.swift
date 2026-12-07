import XCTest
import ZendureCore

/// Caractérisation du pilotage de la batterie (Réglages → Contrôle en 2.x,
/// feuille « Ajuster les limites… » en 3.0). Chaque test fige une règle du
/// comportement 2.6 : quelle confirmation, quel payload, quels appareils.
final class LimitControlTests: XCTestCase {

    // MARK: - Payload (unités envoyées)

    func testReserveAndChargeMaxAreSentInTenthsOfAPercent() {
        XCTAssertEqual(LimitChange.reserve(percent: 20).payload, ["minSoc": 200])
        XCTAssertEqual(LimitChange.reserve(percent: 0).payload, ["minSoc": 0])
        XCTAssertEqual(LimitChange.chargeMax(percent: 95).payload, ["socSet": 950])
    }

    func testLimitsAreSentInWatts() {
        XCTAssertEqual(LimitChange.outputLimit(watts: 800).payload, ["outputLimit": 800])
        XCTAssertEqual(LimitChange.inputLimit(watts: 1200).payload, ["inputLimit": 1200])
    }

    func testFeedInAndAcModeAreSentAsIs() {
        XCTAssertEqual(LimitChange.feedIn(1).payload, ["gridReverse": 1])
        XCTAssertEqual(LimitChange.feedIn(2).payload, ["gridReverse": 2])
        XCTAssertEqual(LimitChange.acMode(1).payload, ["acMode": 1])
        XCTAssertEqual(LimitChange.acMode(2).payload, ["acMode": 2])
    }

    func testEveryApplySendsExactlyOneProperty() {
        let changes: [LimitChange] = [.reserve(percent: 10), .chargeMax(percent: 90), .feedIn(2),
                                      .acMode(2), .outputLimit(watts: 600), .inputLimit(watts: 900)]
        for change in changes { XCTAssertEqual(change.payload.count, 1) }
    }

    // MARK: - Confirmations

    func testReserveAboveCurrentLevelAsksToChargeFromGrid() {
        XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: [25]), .reserveChargesFromGrid)
    }

    func testReserveEqualToLevelNeedsNoConfirmation() {
        // Strictement au-dessus : à égalité, pas de recharge réseau.
        XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: [30]), .none)
    }

    func testReserveBelowLevelNeedsNoConfirmation() {
        XCTAssertEqual(LimitChange.reserve(percent: 20).confirmation(targetLevels: [60]), .none)
    }

    func testUnknownLevelNeverTriggersTheReserveWarning() {
        XCTAssertEqual(LimitChange.reserve(percent: 50).confirmation(targetLevels: [nil]), .none)
    }

    func testOneTargetBelowTheReserveIsEnough() {
        // « Tous les appareils » : un seul appareil sous la réserve suffit.
        XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: [80, 25, nil]),
                       .reserveChargesFromGrid)
    }

    func testOnlyTheTargetsCountForTheReserveWarning() {
        // Un appareil non visé sous la réserve ne compte pas : seule la liste
        // des cibles est passée.
        XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: [80]), .none)
        XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: []), .none)
    }

    func testEnablingFeedInAsksForConfirmation() {
        XCTAssertEqual(LimitChange.feedIn(1).confirmation(targetLevels: [50]), .enableFeedIn)
    }

    func testForbiddingFeedInNeedsNoConfirmation() {
        XCTAssertEqual(LimitChange.feedIn(2).confirmation(targetLevels: [50]), .none)
    }

    func testZeroOutputOrChargeLimitAsksForConfirmation() {
        XCTAssertEqual(LimitChange.outputLimit(watts: 0).confirmation(targetLevels: [50]), .zeroLimit)
        XCTAssertEqual(LimitChange.inputLimit(watts: 0).confirmation(targetLevels: [50]), .zeroLimit)
    }

    func testNonZeroLimitsNeedNoConfirmation() {
        XCTAssertEqual(LimitChange.outputLimit(watts: 50).confirmation(targetLevels: [50]), .none)
        XCTAssertEqual(LimitChange.inputLimit(watts: 100).confirmation(targetLevels: [50]), .none)
    }

    func testZeroOnOtherPropertiesNeedsNoConfirmation() {
        XCTAssertEqual(LimitChange.reserve(percent: 0).confirmation(targetLevels: [50]), .none)
        XCTAssertEqual(LimitChange(property: .acMode, value: 0).confirmation(targetLevels: [50]), .none)
    }

    func testAcModeAndChargeMaxNeverAskForConfirmation() {
        XCTAssertEqual(LimitChange.acMode(1).confirmation(targetLevels: [5]), .none)
        XCTAssertEqual(LimitChange.chargeMax(percent: 70).confirmation(targetLevels: [5]), .none)
    }

    func testPriorityIsReserveThenFeedInThenZero() {
        let levels: [Double?] = [10]
        XCTAssertEqual(LimitChange.confirmation(for: ["minSoc": 300, "gridReverse": 1, "outputLimit": 0],
                                                targetLevels: levels), .reserveChargesFromGrid)
        XCTAssertEqual(LimitChange.confirmation(for: ["gridReverse": 1, "outputLimit": 0],
                                                targetLevels: levels), .enableFeedIn)
        XCTAssertEqual(LimitChange.confirmation(for: ["outputLimit": 0], targetLevels: levels), .zeroLimit)
    }

    func testPureRuleAgreesWithDeviceState() {
        var state = DeviceState()
        for level: Double? in [nil, 10, 29.9, 30, 30.1, 80] {
            state.electricLevel = level
            XCTAssertEqual(state.reserveWouldChargeFromGrid(30),
                           ReserveRule.wouldChargeFromGrid(level: level, reserve: 30))
            XCTAssertEqual(LimitChange.reserve(percent: 30).confirmation(targetLevels: [state.limitSnapshot.electricLevel])
                               == .reserveChargesFromGrid,
                           state.reserveWouldChargeFromGrid(30))
        }
    }

    // MARK: - Cible

    func testSingleControllableDeviceIgnoresTheSelection() {
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a"], selection: nil), ["a"])
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a"], selection: "zzz"), ["a"])
    }

    func testSeveralDevicesTargetNothingUntilChosen() {
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a", "b"], selection: nil), [])
    }

    func testAllTargetsEveryControllableDeviceInOrder() {
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a", "b", "c"], selection: LimitTarget.all), ["a", "b", "c"])
    }

    func testOneChosenDevice() {
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a", "b"], selection: "b"), ["b"])
        XCTAssertEqual(LimitTarget.resolve(controllable: ["a", "b"], selection: "gone"), [])
    }

    func testSeedSourceFallsBackToFirstWhenNothingChosen() {
        // Deux appareils, aucun choisi : la feuille montre les valeurs du
        // premier, pas les valeurs par défaut (« injection interdite »).
        XCTAssertEqual(LimitTarget.seedSource(controllable: ["a", "b"], selection: nil), "a")
    }

    func testSeedSourceFollowsSelection() {
        XCTAssertEqual(LimitTarget.seedSource(controllable: ["a", "b"], selection: "b"), "b")
        XCTAssertEqual(LimitTarget.seedSource(controllable: ["a", "b"], selection: LimitTarget.all), "a")
        XCTAssertNil(LimitTarget.seedSource(controllable: [], selection: nil))
    }

    func testNoControllableDeviceTargetsNothing() {
        XCTAssertEqual(LimitTarget.resolve(controllable: [], selection: LimitTarget.all), [])
    }

    // MARK: - Pré-remplissage des curseurs

    func testDefaultsWhenTheDeviceSaysNothing() {
        var values = LimitControlValues()
        values.seed(from: LimitSnapshot())
        XCTAssertEqual(values, LimitControlValues())
        XCTAssertEqual(values.acMode, 2)
        XCTAssertEqual(values.outputLimit, 800)
        XCTAssertEqual(values.inputLimit, 1200)
        XCTAssertEqual(values.reserve, 20)
        XCTAssertEqual(values.chargeMax, 100)
        XCTAssertEqual(values.feedIn, 2)
    }

    func testSeedRoundsToSliderStepsAndClamps() {
        var values = LimitControlValues()
        values.seed(from: LimitSnapshot(socMin: 12.4, socMax: 62, gridReverse: 0, acMode: 3,
                                        outputLimit: 3000, inputLimit: -5))
        XCTAssertEqual(values.reserve, 10)
        XCTAssertEqual(values.chargeMax, 70)
        XCTAssertEqual(values.feedIn, 2, "0 (désactivée) s'affiche comme interdite")
        XCTAssertEqual(values.acMode, 2, "mode inconnu : valeur par défaut")
        XCTAssertEqual(values.outputLimit, 2400)
        XCTAssertEqual(values.inputLimit, 0)

        values.seed(from: LimitSnapshot(socMin: 80, gridReverse: 1, acMode: 1))
        XCTAssertEqual(values.reserve, 50)
        XCTAssertEqual(values.feedIn, 1)
        XCTAssertEqual(values.acMode, 1)
    }

    // MARK: - Écritures séquentielles

    struct Failure: Error {}

    func testWritesEveryDeviceInOrder() async {
        var written: [String] = []
        let outcome = await LimitWriter.run(ids: ["a", "b", "c"]) { written.append($0) }
        XCTAssertEqual(written, ["a", "b", "c"])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.done, 3)
        XCTAssertEqual(outcome.total, 3)
    }

    func testFirstFailureStopsTheSeriesAndSaysWhere() async {
        var written: [String] = []
        let outcome = await LimitWriter.run(ids: ["a", "b", "c"]) { id in
            if id == "b" { throw Failure() }
            written.append(id)
        }
        XCTAssertEqual(written, ["a"], "c n'est jamais tenté")
        XCTAssertFalse(outcome.succeeded)
        XCTAssertEqual(outcome.done, 1)
        XCTAssertEqual(outcome.total, 3)
        XCTAssertEqual(outcome.failure?.id, "b")
    }

    func testResendGuardIsTwoSeconds() {
        XCTAssertEqual(LimitWriter.resendGuard, .seconds(2))
    }

    // MARK: - Valeurs actuelles (journal)

    func testWireValueOfCurrentState() {
        let snapshot = LimitSnapshot(electricLevel: 40, socMin: 12.5, socMax: 95, gridReverse: 2, acMode: 1,
                                     outputLimit: 799.6, inputLimit: 1200)
        XCTAssertEqual(snapshot.wireValue(.minSoc), 125)
        XCTAssertEqual(snapshot.wireValue(.socSet), 950)
        XCTAssertEqual(snapshot.wireValue(.gridReverse), 2)
        XCTAssertEqual(snapshot.wireValue(.acMode), 1)
        XCTAssertEqual(snapshot.wireValue(.outputLimit), 800)
        XCTAssertEqual(snapshot.wireValue(.inputLimit), 1200)
        XCTAssertNil(LimitSnapshot().wireValue(.minSoc))
    }

    func testAcceptedValuesMatchTheControls() {
        XCTAssertTrue(LimitProperty.minSoc.accepts(500))
        XCTAssertFalse(LimitProperty.minSoc.accepts(510))
        XCTAssertTrue(LimitProperty.socSet.accepts(700))
        XCTAssertFalse(LimitProperty.socSet.accepts(690))
        XCTAssertFalse(LimitProperty.gridReverse.accepts(0))
        XCTAssertTrue(LimitProperty.gridReverse.accepts(1))
        XCTAssertFalse(LimitProperty.acMode.accepts(3))
        XCTAssertTrue(LimitProperty.outputLimit.accepts(0))
        XCTAssertFalse(LimitProperty.inputLimit.accepts(2500))
    }
}
