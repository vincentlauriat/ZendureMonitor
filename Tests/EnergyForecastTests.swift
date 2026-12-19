import XCTest
import ZendureCore

final class EnergyForecastTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 1_800_000_000)

    /// Un jour de courbes avec un échantillon par tranche, fourni par `sample`.
    private func day(_ key: String = "2027-01-15",
                     _ sample: (Int) -> DayCurves.Sample?) -> DayCurves {
        var curves = DayCurves(day: key)
        for bucket in 0..<DayCurves.bucketCount {
            guard let value = sample(bucket) else { continue }
            curves.ingest(value, at: midnight.addingTimeInterval(Double(bucket * 300)),
                          minuteOfDay: bucket * 5, maxDt: 600)
        }
        return curves
    }

    private func quarterPoints(_ watts: Double, count: Int) -> [SolarForecast.Point] {
        (0..<count).map { SolarForecast.Point(date: midnight.addingTimeInterval(Double($0) * 900), watts: watts) }
    }

    func testProfileAveragesDaysAndNeedsTwo() {
        let a = day { _ in .init(solar: 0, home: 200, battery: 0) }
        let b = day { bucket in bucket < 10 ? .init(solar: 0, home: 400, battery: 0) : nil }
        let profile = EnergyForecast.profile([a.home, b.home])
        XCTAssertEqual(profile[0]!, 300, accuracy: 0.001)
        XCTAssertNil(profile[50], "une seule journée ne fait pas un profil")
    }

    /// `home` comprend déjà le soutirage : le réseau n'est pas compté deux fois.
    func testLoadProfileDoesNotCountGridTwice() {
        let a = day { _ in .init(solar: 0, home: 250, battery: 0, gridToHome: 50) }
        let b = day { _ in .init(solar: 0, home: 200, battery: 0) }
        XCTAssertEqual(EnergyForecast.loadProfile([a, b])[3]!, 225, accuracy: 0.001)
    }

    private var paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func paris(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testValueAveragesQuarter() {
        var profile = [Double?](repeating: nil, count: DayCurves.bucketCount)
        profile[0] = 100; profile[1] = 200; profile[2] = nil
        XCTAssertEqual(EnergyForecast.value(of: profile, at: paris(2027, 1, 15, 0), calendar: paris)!, 150, accuracy: 0.001)
        XCTAssertNil(EnergyForecast.value(of: profile, at: paris(2027, 1, 15, 0, 15), calendar: paris))
        XCTAssertNil(EnergyForecast.value(of: profile, at: paris(2027, 1, 14, 23, 59), calendar: paris))
    }

    /// Les tranches sont rangées à l'heure murale : les jours de changement
    /// d'heure, 18:00 lit la tranche de 18:00 et 23:30 reste dans le jour.
    func testValueUsesWallClockOnDaylightSavingDays() {
        let profile: [Double?] = (0..<DayCurves.bucketCount).map { Double($0 / 12) }
        for day in [paris(2027, 3, 28, 18), paris(2027, 10, 31, 18)] {
            XCTAssertEqual(EnergyForecast.value(of: profile, at: day, calendar: paris)!, 18, accuracy: 0.001)
        }
        XCTAssertEqual(EnergyForecast.value(of: profile, at: paris(2027, 10, 31, 23, 30), calendar: paris)!, 23, accuracy: 0.001)
    }

    /// Une tranche vue par un seul jour prend la moyenne de son heure.
    func testProfileFillsGapsWithHourlyMean() {
        let a = day { _ in .init(solar: 0, home: 200, battery: 0) }
        let b = day { bucket in bucket % 12 < 6 ? .init(solar: 0, home: 400, battery: 0) : nil }
        let profile = EnergyForecast.profile([a.home, b.home])
        XCTAssertEqual(profile[0]!, 300, accuracy: 0.001)
        XCTAssertEqual(profile[8]!, 300, accuracy: 0.001, "trou comblé par la moyenne de l'heure")
    }

    func testCalibrateFromLevelChanges() {
        // Décharge 1200 W pendant 5 min = 100 Wh par tranche, 1 point par tranche
        // → 100 Wh/pt ; charge 1200 W, 0,5 point par tranche → 200 Wh/pt.
        let discharging = day { bucket in
            bucket < 40 ? .init(solar: 0, home: 1200, battery: 1200, soc: 90 - Double(bucket)) : nil
        }
        let charging = day("2027-01-16") { bucket in
            bucket < 40 ? .init(solar: 1200, home: 0, battery: -1200, soc: 20 + Double(bucket) / 2) : nil
        }
        let calibration = EnergyForecast.calibrate([discharging, charging])!
        XCTAssertEqual(calibration.whPerPointDischarging, 100, accuracy: 0.001)
        XCTAssertEqual(calibration.whPerPointCharging, 200, accuracy: 0.001)
    }

    func testCalibrateNeedsBothDirections() {
        let discharging = day { bucket in
            bucket < 40 ? .init(solar: 0, home: 1200, battery: 1200, soc: 90 - Double(bucket)) : nil
        }
        XCTAssertNil(EnergyForecast.calibrate([discharging]))
    }

    func testSurplusChargesUpToCeiling() {
        let steps = EnergyForecast.simulate(
            battery: .init(level: 95, floor: 10, ceiling: 100, outputLimit: nil),
            calibration: .init(capacityWh: 10_000),
            solar: quarterPoints(2200, count: 8), load: { _ in 200 })
        // 2000 W de surplus × 0,25 h = 500 Wh = 5 points : plein au premier pas.
        XCTAssertEqual(steps[0].batteryWatts, -2000, accuracy: 0.001)
        XCTAssertEqual(steps[0].level, 100, accuracy: 0.001)
        XCTAssertEqual(steps[1].batteryWatts, 0, accuracy: 0.001)
        XCTAssertTrue(steps.allSatisfy { $0.gridWatts == 0 })
    }

    func testDeficitDrainsToFloorThenGrid() {
        let steps = EnergyForecast.simulate(
            battery: .init(level: 12, floor: 10, ceiling: 100, outputLimit: nil),
            calibration: .init(capacityWh: 10_000),
            solar: quarterPoints(0, count: 3), load: { _ in 400 })
        // 2 points disponibles = 200 Wh : 100 Wh par pas à 400 W.
        XCTAssertEqual(steps[0].batteryWatts, 400, accuracy: 0.001)
        XCTAssertEqual(steps[0].level, 11, accuracy: 0.001)
        XCTAssertEqual(steps[1].level, 10, accuracy: 0.001)
        XCTAssertEqual(steps[2].batteryWatts, 0, accuracy: 0.001)
        XCTAssertEqual(steps[2].gridWatts, 400, accuracy: 0.001)
    }

    func testOutputLimitSendsRestToGrid() {
        let steps = EnergyForecast.simulate(
            battery: .init(level: 80, floor: 10, ceiling: 100, outputLimit: 800),
            calibration: .init(capacityWh: 10_000),
            solar: quarterPoints(0, count: 2), load: { _ in 1500 })
        XCTAssertEqual(steps[0].batteryWatts, 800, accuracy: 0.001)
        XCTAssertEqual(steps[0].gridWatts, 700, accuracy: 0.001)
    }

    func testZeroOutputLimitIsIgnored() {
        let steps = EnergyForecast.simulate(
            battery: .init(level: 80, floor: 10, ceiling: 100, outputLimit: 0),
            calibration: .init(capacityWh: 10_000),
            solar: quarterPoints(0, count: 2), load: { _ in 500 })
        XCTAssertEqual(steps[0].batteryWatts, 500, accuracy: 0.001)
        XCTAssertEqual(steps[0].gridWatts, 0, accuracy: 0.001)
    }

    func testCalibrationIgnoresChargingAtCeiling() {
        let charging = day { bucket in
            bucket < 40 ? .init(solar: 1200, home: 0, battery: -1200, soc: 20 + Double(bucket) / 2) : nil
        }
        let balancing = day("2027-01-16") { bucket in
            bucket < 40 ? .init(solar: 1200, home: 0, battery: -1200, soc: 100) : nil
        }
        let discharging = day("2027-01-17") { bucket in
            bucket < 40 ? .init(solar: 0, home: 1200, battery: 1200, soc: 90 - Double(bucket)) : nil
        }
        let calibration = EnergyForecast.calibrate([charging, balancing, discharging])!
        XCTAssertEqual(calibration.whPerPointCharging, 200, accuracy: 0.001)
    }

    func testStopsWithoutLoad() {
        let steps = EnergyForecast.simulate(
            battery: .init(level: 50, floor: 10, ceiling: 100, outputLimit: nil),
            calibration: .init(capacityWh: 10_000),
            solar: quarterPoints(0, count: 4),
            load: { [midnight] date in date < midnight.addingTimeInterval(1800) ? 300 : nil })
        XCTAssertEqual(steps.count, 2)
    }
}

final class EnergyForecastStorageTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let calibration = EnergyForecast.Calibration(capacityWh: 10_000)

    private func points(_ watts: [Double]) -> [SolarForecast.Point] {
        watts.enumerated().map { SolarForecast.Point(date: start.addingTimeInterval(Double($0.offset) * 900), watts: $0.element) }
    }

    func testReserveReachedThenGrid() {
        let battery = EnergyForecast.Battery(level: 12, floor: 10, ceiling: 100, outputLimit: nil)
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([0, 0, 0, 0]), load: { _ in 400 })
        let storage = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: start, load: { _ in 400 })
        // 200 Wh utilisables à 400 W : deux quarts d'heure.
        XCTAssertEqual(storage.reserveReachedAt, start.addingTimeInterval(1800))
        XCTAssertEqual(storage.usableWh, 200, accuracy: 0.001)
        XCTAssertEqual(storage.usableDuration!, 1800, accuracy: 0.001)
        XCTAssertEqual(storage.gridWh, 200, accuracy: 0.001)
        XCTAssertEqual(storage.gridSpans, [DateInterval(start: start.addingTimeInterval(1800), end: start.addingTimeInterval(3600))])
        XCTAssertNil(storage.fullAt)
        XCTAssertFalse(storage.startsAtReserve)
    }

    func testFullAtAndNoReserve() {
        let battery = EnergyForecast.Battery(level: 95, floor: 10, ceiling: 100, outputLimit: nil)
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([1200, 1200, 1200]), load: { _ in 200 })
        let storage = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: start, load: { _ in 200 })
        // 1000 W × 0,25 h = 250 Wh = 2,5 points par pas : plein à la fin du 2ᵉ.
        XCTAssertEqual(storage.fullAt, start.addingTimeInterval(1800))
        XCTAssertNil(storage.reserveReachedAt)
        XCTAssertEqual(storage.gridWh, 0)
        XCTAssertTrue(storage.gridSpans.isEmpty)
    }

    func testStartsAtBounds() {
        let empty = EnergyForecast.Battery(level: 10, floor: 10, ceiling: 100, outputLimit: nil)
        let storage = EnergyForecast.storage(steps: [], battery: empty, calibration: calibration,
                                             start: start, load: { _ in 300 })
        XCTAssertTrue(storage.startsAtReserve)
        XCTAssertNil(storage.reserveReachedAt)
        XCTAssertEqual(storage.usableDuration, 0)

        let full = EnergyForecast.Battery(level: 100, floor: 10, ceiling: 100, outputLimit: nil)
        XCTAssertTrue(EnergyForecast.storage(steps: [], battery: full, calibration: calibration,
                                             start: start, load: { _ in 300 }).startsFull)
    }

    func testSimulatedUntilMarksTruncation() {
        let battery = EnergyForecast.Battery(level: 80, floor: 10, ceiling: 100, outputLimit: nil)
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([0, 0, 0, 0]),
                                            load: { [start] date in date < start.addingTimeInterval(1800) ? 300 : nil })
        let storage = EnergyForecast.storage(steps: steps, battery: battery, calibration: calibration,
                                             start: start, load: { _ in 300 })
        XCTAssertEqual(storage.simulatedUntil, start.addingTimeInterval(1800))
        XCTAssertNil(storage.reserveReachedAt)
    }

    func testUsableDurationUnknownWithoutLoad() {
        let battery = EnergyForecast.Battery(level: 80, floor: 10, ceiling: 100, outputLimit: nil)
        let storage = EnergyForecast.storage(steps: [], battery: battery, calibration: calibration,
                                             start: start, load: { _ in nil })
        XCTAssertNil(storage.usableDuration)
    }
}

final class EnergyForecastScenarioTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let calibration = EnergyForecast.Calibration(capacityWh: 10_000)

    private func points(_ watts: [Double]) -> [SolarForecast.Point] {
        watts.enumerated().map { SolarForecast.Point(date: start.addingTimeInterval(Double($0.offset) * 900), watts: $0.element) }
    }

    func testFlowsAddUp() {
        // 1 kW de soleil, maison à 400 W, batterie presque pleine : 600 W de surplus,
        // dont une partie seulement entre dans la batterie.
        let battery = EnergyForecast.Battery(level: 99.9, floor: 10, ceiling: 100, outputLimit: nil)
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([1000, 1000]), load: { _ in 400 })
        for step in steps {
            XCTAssertEqual(step.solarToHomeWatts + step.solarToBatteryWatts + step.surplusWatts,
                           step.solarWatts, accuracy: 0.001)
            XCTAssertEqual(step.solarToHomeWatts + step.batteryToHomeWatts + step.gridWatts,
                           step.homeWatts, accuracy: 0.001)
        }
        XCTAssertGreaterThan(steps[1].surplusWatts, 590)
    }

    func testChargeLimitCapsCharging() {
        let battery = EnergyForecast.Battery(level: 50, floor: 10, ceiling: 100, outputLimit: nil, chargeLimit: 300)
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([2000, 2000]), load: { _ in 200 })
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].solarToBatteryWatts, 300, accuracy: 0.001)
        XCTAssertEqual(steps[0].surplusWatts, 1500, accuracy: 0.001)
    }

    func testScenarioScalesSolarAndAddsAppliance() {
        let scenario = EnergyForecast.Scenario(
            solarFactor: 0.5,
            extraLoads: [.init(watts: 1000, start: start.addingTimeInterval(900), duration: 900)])
        XCTAssertEqual(scenario.solar(points([800])).first?.watts, 400)
        let load = scenario.load({ _ in 300 }, shape: nil)
        XCTAssertEqual(load(start), 300)
        XCTAssertEqual(load(start.addingTimeInterval(900)), 1300)
        XCTAssertEqual(load(start.addingTimeInterval(1800)), 300)
        XCTAssertNil(scenario.load({ _ in nil }, shape: nil)(start))
    }

    func testLoadShapeBaseloadAndDailyEnergy() {
        // 90 % des tranches à 200 W, 10 % à 1 200 W.
        let profile: [Double?] = (0..<DayCurves.bucketCount).map { $0 % 10 == 0 ? 1200 : 200 }
        let shape = try! XCTUnwrap(EnergyForecast.loadShape(profile))
        XCTAssertEqual(shape.baseloadWatts, 200)
        // 29 tranches de 5 min à 1 000 W au-dessus du talon.
        XCTAssertEqual(shape.variableWh, 29 * 1000 * 5 / 60, accuracy: 0.001)
        XCTAssertEqual(shape.dailyWh, 200 * 24 + 29 * 1000 * 5 / 60, accuracy: 0.001)
        XCTAssertNil(EnergyForecast.loadShape([nil, nil]))
    }

    func testTargetAndBaseloadKeepShapeAndHitTarget() {
        let profile: [Double?] = (0..<DayCurves.bucketCount).map { $0 % 2 == 0 ? 1000 : 200 }
        let shape = try! XCTUnwrap(EnergyForecast.loadShape(profile))
        // Talon 300 W, cible 12 kWh : 7,2 kWh de talon, 4,8 kWh répartis selon la forme.
        let scenario = EnergyForecast.Scenario(targetDailyWh: 12_000, baseloadWatts: 300)
        let base: (Date) -> Double? = { date in
            Int(date.timeIntervalSince1970 / 300) % 2 == 0 ? 1000 : 200
        }
        let load = scenario.load(base, shape: shape)
        let day = (0..<DayCurves.bucketCount).map { Date(timeIntervalSince1970: Double($0) * 300) }
        let total = day.reduce(0) { $0 + load($1)! * 5 / 60 }
        XCTAssertEqual(total, 12_000, accuracy: 1)
        XCTAssertEqual(load(day[1])!, 300, accuracy: 0.001)

        // Cible sous le talon sur 24 h : la maison reste au talon.
        let low = EnergyForecast.Scenario(targetDailyWh: 1000, baseloadWatts: 300)
        XCTAssertEqual(low.variableFactor(shape), 0)
        XCTAssertEqual(low.load(base, shape: shape)(day[0])!, 300, accuracy: 0.001)
    }

    func testBalanceAndRatios() {
        let battery = EnergyForecast.Battery(level: 50, floor: 10, ceiling: 100, outputLimit: nil)
        // Un quart d'heure de soleil (800 W pour 400 W de maison), puis la nuit.
        let steps = EnergyForecast.simulate(battery: battery, calibration: calibration,
                                            solar: points([800, 0]), load: { _ in 400 })
        let balance = EnergyForecast.balance(steps)
        XCTAssertEqual(balance.solarWh, 200, accuracy: 0.001)
        XCTAssertEqual(balance.homeWh, 200, accuracy: 0.001)
        XCTAssertEqual(balance.solarToBatteryWh, 100, accuracy: 0.001)
        XCTAssertEqual(balance.batteryToHomeWh, 100, accuracy: 0.001)
        XCTAssertEqual(balance.gridWh, 0, accuracy: 0.001)
        XCTAssertEqual(balance.selfSufficiency ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(balance.selfConsumption ?? 0, 1, accuracy: 0.001)
    }
}
