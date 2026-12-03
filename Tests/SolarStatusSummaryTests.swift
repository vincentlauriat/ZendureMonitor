import XCTest
import ZendureCore

/// Phrase de l'intent « État de l'installation solaire ». Le bundle de test
/// n'embarque pas le catalogue : les phrases sortent dans la langue source
/// (français), ce qui fige aussi les clés du catalogue.
final class SolarStatusSummaryTests: XCTestCase {
    // MARK: - État du réseau

    func testGridNotMeasuredWithoutSmartCT() {
        XCTAssertEqual(SolarStatusSummary.GridState(ctTotal: nil, gridIn: 0), .notMeasured)
    }

    func testGridExportingWhenCTIsNegative() {
        XCTAssertEqual(SolarStatusSummary.GridState(ctTotal: -320, gridIn: 0), .exporting(watts: 320))
    }

    func testGridImportingAboveThreshold() {
        XCTAssertEqual(SolarStatusSummary.GridState(ctTotal: 480, gridIn: 0), .importing(watts: 480))
    }

    func testGridSelfSuppliedUnderThreshold() {
        // Bruit de mesure sous le seuil de 50 W : autoconsommation.
        XCTAssertEqual(SolarStatusSummary.GridState(ctTotal: 30, gridIn: 0), .selfSupplied)
    }

    func testGridChargeFromMainsIsNotHouseDraw() {
        // 600 W tirés du réseau, dont 580 W de charge secteur du SolarFlow :
        // la maison seule reste sous le seuil.
        XCTAssertEqual(SolarStatusSummary.GridState(ctTotal: 600, gridIn: 580), .selfSupplied)
    }

    // MARK: - Phrases

    func testFullSentence() {
        let summary = SolarStatusSummary.reading(.init(solarW: 842, batteryPercent: 76.4, homeW: 540,
                                                       grid: .importing(watts: 120)))
        XCTAssertEqual(summary.text,
                       "Zendure Monitor : solaire 842 W, batterie 76 %, maison 540 W, soutirage réseau 120 W")
    }

    func testSentenceWithoutBatteryLevel() {
        let summary = SolarStatusSummary.reading(.init(solarW: 0, batteryPercent: nil, homeW: 210,
                                                       grid: .notMeasured))
        XCTAssertEqual(summary.text, "Zendure Monitor : solaire 0 W, maison 210 W, réseau non mesuré")
    }

    func testSentenceExportAndSelfSupplied() {
        XCTAssertEqual(SolarStatusSummary.reading(.init(solarW: 900, batteryPercent: 100, homeW: 300,
                                                        grid: .exporting(watts: 600))).text,
                       "Zendure Monitor : solaire 900 W, batterie 100 %, maison 300 W, injection réseau 600 W")
        XCTAssertEqual(SolarStatusSummary.reading(.init(solarW: 400, batteryPercent: 50, homeW: 380,
                                                        grid: .selfSupplied)).text,
                       "Zendure Monitor : solaire 400 W, batterie 50 %, maison 380 W, la maison vit sur son solaire et sa batterie")
    }

    func testOfflineAndWaitingMessages() {
        XCTAssertEqual(SolarStatusSummary.offline.text, "Zendure Monitor : installation hors ligne")
        XCTAssertEqual(SolarStatusSummary.waiting.text,
                       "Zendure Monitor : pas encore de données. Réessayez dans quelques secondes.")
        XCTAssertEqual(SolarStatusSummary.unreachable.text,
                       "Zendure Monitor : le SolarFlow ne répond pas. Vérifiez qu'il est allumé et joignable.")
    }

    func testBatteryLevelIsTruncatedLikeTheMenuBar() {
        let summary = SolarStatusSummary.reading(.init(solarW: 10, batteryPercent: 76.9, homeW: 10,
                                                       grid: .selfSupplied))
        XCTAssertTrue(summary.text.contains("batterie 76 %"), summary.text)
    }
}
