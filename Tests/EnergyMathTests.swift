import XCTest
import ZendureCore

final class EnergyMathTests: XCTestCase {

    // MARK: - solarToBattery

    func testSolarCoversCharge() {
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 800, charge: 300, gridIn: 0), 300)
    }

    func testGridChargeExcluded() {
        // Charge AC heures creuses, la nuit : rien ne vient du solaire.
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 0, charge: 1200, gridIn: 1200), 0)
    }

    func testMixedChargePartlySolar() {
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 500, charge: 700, gridIn: 300), 400)
    }

    func testChargeCappedBySolar() {
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 200, charge: 700, gridIn: 0), 200)
    }

    func testNoCharge() {
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 900, charge: 0, gridIn: 0), 0)
    }

    func testGridExceedsCharge() {
        // Bypass réseau → maison : la différence négative ne doit pas déborder.
        XCTAssertEqual(EnergyMath.solarToBattery(solar: 400, charge: 100, gridIn: 500), 0)
    }

    // MARK: - storedShare

    func testStoredShare() {
        XCTAssertEqual(EnergyMath.storedShare(storedWh: 250, solarWh: 1000), 0.25)
    }

    func testStoredShareNilWhenNoProduction() {
        XCTAssertNil(EnergyMath.storedShare(storedWh: 0, solarWh: 0.2))
    }

    func testStoredShareCappedAtOne() {
        XCTAssertEqual(EnergyMath.storedShare(storedWh: 1200, solarWh: 1000), 1)
    }

    // MARK: - homeTotal

    func testHomeTotalWhileDrawing() {
        // Maison tire 120 W du réseau en plus des 300 W du SolarFlow.
        XCTAssertEqual(EnergyMath.homeTotal(ctTotal: 120, gridIn: 0, outputHome: 300), 420)
    }

    func testHomeTotalWhileExporting() {
        // Injection : le Smart CT mesure −286 W, la maison ne consomme que
        // 528 − 286 = 242 W de la sortie SolarFlow.
        XCTAssertEqual(EnergyMath.homeTotal(ctTotal: -286, gridIn: 0, outputHome: 528), 242)
    }

    func testHomeTotalExcludesACCharge() {
        // Charge secteur 800 W, maison 150 W : le CT voit 950 W.
        XCTAssertEqual(EnergyMath.homeTotal(ctTotal: 950, gridIn: 800, outputHome: 0), 150)
    }

    func testOutputToHomeSplitsExport() {
        XCTAssertEqual(EnergyMath.outputToHome(ctTotal: -352, gridIn: 0, outputHome: 580), 228)
        // Soutirage : toute la sortie va à la maison, le réseau complète.
        XCTAssertEqual(EnergyMath.outputToHome(ctTotal: 120, gridIn: 0, outputHome: 300), 300)
    }

    func testHomeTotalNeverNegative() {
        XCTAssertEqual(EnergyMath.homeTotal(ctTotal: -400, gridIn: 0, outputHome: 300), 0)
    }

    // MARK: - cloudFactor (Kasten–Czeplak)

    func testCloudFactorClearSky() {
        XCTAssertEqual(EnergyMath.cloudFactor(coverPercent: 0), 1)
    }

    func testCloudFactorOvercast() {
        XCTAssertEqual(EnergyMath.cloudFactor(coverPercent: 100), 0.25, accuracy: 0.0001)
    }

    func testCloudFactorHalfCover() {
        // 1 − 0,75 × 0,5^3,4 ≈ 0,929
        XCTAssertEqual(EnergyMath.cloudFactor(coverPercent: 50), 0.9290, accuracy: 0.001)
    }

    func testCloudFactorClampsOutOfRangeInput() {
        XCTAssertEqual(EnergyMath.cloudFactor(coverPercent: -10), 1)
        XCTAssertEqual(EnergyMath.cloudFactor(coverPercent: 140), 0.25, accuracy: 0.0001)
    }

    // MARK: - isDrawingFromGrid

    func testSelfConsumptionWhenCTBelowThreshold() {
        XCTAssertFalse(EnergyMath.isDrawingFromGrid(ctTotal: 0, gridIn: 0))
        XCTAssertFalse(EnergyMath.isDrawingFromGrid(ctTotal: 50, gridIn: 0))
    }

    func testGridDrawWhenCTAboveThreshold() {
        XCTAssertTrue(EnergyMath.isDrawingFromGrid(ctTotal: 51, gridIn: 0))
        XCTAssertTrue(EnergyMath.isDrawingFromGrid(ctTotal: 2089, gridIn: 0))
    }

    func testAcChargingIsNotCountedAsHomeGridDraw() {
        // Le CT voit 800 W, dont 780 W de charge secteur du SolarFlow.
        XCTAssertFalse(EnergyMath.isDrawingFromGrid(ctTotal: 800, gridIn: 780))
        XCTAssertTrue(EnergyMath.isDrawingFromGrid(ctTotal: 800, gridIn: 600))
    }
}
