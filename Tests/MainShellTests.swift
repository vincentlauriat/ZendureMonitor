import XCTest
import ZendureCore

final class MainSectionTests: XCTestCase {
    private func section(_ string: String) -> MainSection? {
        DeepLink.parse(URL(string: string)!).map(MainSection.init)
    }

    func testDeepLinksOpenTheReplacingSection() {
        XCTAssertEqual(section("zendure-monitor://dashboard"), .now)
        XCTAssertEqual(section("zendure-monitor://history"), .energy)
        XCTAssertEqual(section("zendure-monitor://history/day?date=2026-11-28"), .energy)
        XCTAssertEqual(section("zendure-monitor://sunroad"), .sun)
        XCTAssertNil(section("zendure-monitor://settings"))
    }

    func testStoredSectionFallsBackToNow() {
        let defaults = UserDefaults(suiteName: "MainSectionTests")!
        defer { defaults.removePersistentDomain(forName: "MainSectionTests") }
        XCTAssertEqual(MainSection.stored(in: defaults), .now)
        defaults.set("sun", forKey: MainSection.defaultsKey)
        XCTAssertEqual(MainSection.stored(in: defaults), .sun)
        defaults.set("bogus", forKey: MainSection.defaultsKey)
        XCTAssertEqual(MainSection.stored(in: defaults), .now)
    }

    func testRawValuesAreStable() {
        XCTAssertEqual(MainSection.allCases.map(\.rawValue), ["now", "energy", "projections", "history", "sun", "devices"])
    }
}

final class PanelRowsMigrationTests: XCTestCase {
    private let suite = "PanelRowsMigrationTests"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testCopiesLegacyCardChoices() {
        defaults.set(false, forKey: "showSolarCard")
        defaults.set(true, forKey: "showBatteryCard")
        defaults.set(false, forKey: "showConsumptionCard")
        defaults.set(false, forKey: "showFlowsCard")
        defaults.set(false, forKey: "showHistoryCard")
        PanelRows.migrate(defaults)
        XCTAssertEqual(defaults.object(forKey: PanelRows.solarKey) as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: PanelRows.batteryKey) as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: PanelRows.homeKey) as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: PanelRows.flowKey) as? Bool, false)
        // No 2.x card for the grid row: stays unset (default true).
        XCTAssertNil(defaults.object(forKey: PanelRows.gridKey))
    }

    func testKeepsLegacyKeys() {
        defaults.set(false, forKey: "showSolarCard")
        PanelRows.migrate(defaults)
        XCTAssertEqual(defaults.object(forKey: "showSolarCard") as? Bool, false)
    }

    func testDoesNotOverwriteAnExistingRowChoice() {
        defaults.set(true, forKey: PanelRows.solarKey)
        defaults.set(false, forKey: "showSolarCard")
        PanelRows.migrate(defaults)
        XCTAssertEqual(defaults.object(forKey: PanelRows.solarKey) as? Bool, true)
    }

    func testNothingToMigrateWritesNothing() {
        PanelRows.migrate(defaults)
        for key in [PanelRows.solarKey, PanelRows.batteryKey, PanelRows.homeKey, PanelRows.gridKey, PanelRows.flowKey] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }
}

final class SavingsFormatTests: XCTestCase {
    private let french = Locale(identifier: "fr_FR")
    private let english = Locale(identifier: "en_US")

    func testCurrencyFollowsTheLocale() {
        XCTAssertEqual(Format.currency(1.92, locale: french), 1.92.formatted(.currency(code: "EUR").locale(french)))
        XCTAssertEqual(Format.currency(1.92, locale: english), "€1.92")
        // French: decimal comma, euro sign after the amount — never "1.92 €".
        XCTAssertTrue(Format.currency(1.92, locale: french).hasPrefix("1,92"))
        XCTAssertTrue(Format.currency(1.92, locale: french).hasSuffix("€"))
    }

    func testSavingsFromProduction() {
        let english = Format.savings(wh: 9600, pricePerKWh: 0.20, co2GramsPerKWh: 55, locale: english)
        XCTAssertEqual(english.money, "€1.92")
        XCTAssertEqual(english.co2, "0.5 kg")
        let french = Format.savings(wh: 9600, pricePerKWh: 0.20, co2GramsPerKWh: 55, locale: french)
        XCTAssertTrue(french.money.hasPrefix("1,92"))
        XCTAssertEqual(french.co2, "0,5 kg")
    }

    func testNegativeProductionCountsAsZero() {
        XCTAssertEqual(Format.savings(wh: -50, pricePerKWh: 0.2, co2GramsPerKWh: 55, locale: english).money, "€0.00")
    }
}
