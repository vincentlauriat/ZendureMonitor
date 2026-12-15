import XCTest
import ZendureCore

/// Lecture des plages creuses enregistrées et coût d'une projection au prix unique.
@MainActor
final class OffPeakSettingsTests: XCTestCase {
    private func defaults(_ value: Any?) -> UserDefaults {
        let suite = "test-offpeak-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        if let value { defaults.set(value, forKey: "offPeakRanges") }
        return defaults
    }

    func testMissingOrEmptyGivesDefaultRange() {
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults(nil)), [Monitor.defaultOffPeakRange])
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults([Int]())), [Monitor.defaultOffPeakRange])
    }

    func testGarbageGivesDefaultRange() {
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults("22:00-06:00")), [Monitor.defaultOffPeakRange])
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults(["a", "b"])), [Monitor.defaultOffPeakRange])
    }

    func testOddCountDropsIncompletePair() {
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults([1320, 360, 720])),
                       [.init(startMinute: 1320, endMinute: 360)])
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults([720])), [Monitor.defaultOffPeakRange])
    }

    func testKeepsAtMostTwoRanges() {
        XCTAssertEqual(Monitor.offPeakRanges(from: defaults([60, 360, 720, 840, 1000, 1100])),
                       [.init(startMinute: 60, endMinute: 360), .init(startMinute: 720, endMinute: 840)])
    }

    /// Option coupée, prix unique : le coût de la projection est exactement
    /// l'ancien calcul, énergie réseau × prix.
    func testSinglePriceOutcomeCostMatchesOldFormula() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let solar = (0..<96).map {
            SolarForecast.Point(date: start.addingTimeInterval(Double($0) * 900), watts: $0 % 48 < 24 ? 0 : 900)
        }
        let profile = [Double?](repeating: 600, count: DayCurves.bucketCount)
        let inputs = ProjectionInputs(
            start: start, horizonHours: 24, hasSite: true, hasPanelArrays: true, weatherError: nil,
            solar: [.forecast: solar, .clear: solar, .overcast: solar], loadProfile: profile,
            loadShape: EnergyForecast.loadShape(profile), hasConsumption: true,
            calibration: .init(capacityWh: 5000), calibrated: false,
            current: CurrentBattery(level: 40, knownFloor: 10, knownCeiling: 100, outputLimit: nil,
                                    inputLimit: 800))
        var settings = ScenarioSettings()
        settings.gridCharging = true   // ignorée : pas d'heures creuses
        let pair = try XCTUnwrap(Outcome.pair(inputs: inputs, settings: settings, tariff: .single(0.2016)))
        let balance = pair.scenario.balance
        XCTAssertGreaterThan(balance.gridWh, 0)
        XCTAssertEqual(balance.gridToBatteryWh, 0)
        XCTAssertEqual(pair.scenario.gridCost, balance.gridWh / 1000 * 0.2016, accuracy: 1e-9)
        XCTAssertEqual(pair.reference.gridCost, pair.reference.balance.gridWh / 1000 * 0.2016, accuracy: 1e-9)
    }

    func testTargetIgnoredByIsModifiedWhileChargingOff() {
        var settings = ScenarioSettings()
        settings.gridChargeTarget = 50
        XCTAssertFalse(settings.isModified)
        settings.gridCharging = true
        XCTAssertTrue(settings.isModified)
    }
}
