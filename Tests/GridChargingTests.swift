import XCTest
import ZendureCore

/// Charge depuis le réseau en heures creuses dans `EnergyForecast.simulate`.
final class GridChargingTests: XCTestCase {
    private let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func paris(_ hour: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: hour, minute: minute))!
    }

    /// Heures creuses 22:00–06:00.
    private let tariff = Tariff(peakPrice: 0.25, offPeakPrice: 0.15,
                                offPeakRanges: [.init(start: (22, 0), end: (6, 0))])

    /// Pas d'un quart d'heure sans soleil, à partir de `hour`.
    private func night(from hour: Int, count: Int) -> [SolarForecast.Point] {
        (0..<count).map { .init(date: paris(hour).addingTimeInterval(Double($0) * 900), watts: 0) }
    }

    private func simulate(level: Double, floor: Double = 10, ceiling: Double = 100, target: Double,
                          from hour: Int, count: Int, load: Double = 0,
                          charging: Bool = true) -> [EnergyForecast.Step] {
        EnergyForecast.simulate(
            battery: .init(level: level, floor: floor, ceiling: ceiling, outputLimit: nil),
            calibration: .init(capacityWh: 10_000), solar: night(from: hour, count: count),
            load: { _ in load },
            gridCharging: charging ? .init(tariff: tariff, targetLevel: target, watts: 800) : nil,
            calendar: paris)
    }

    func testChargesOnlyInsideOffPeakRange() {
        // 21:00 → 23:00 : les 4 premiers pas sont en heures pleines.
        let steps = simulate(level: 20, target: 80, from: 21, count: 8)
        for step in steps.prefix(4) {
            XCTAssertEqual(step.gridToBatteryWatts, 0)
            XCTAssertEqual(step.level, 20, accuracy: 0.001)
        }
        for step in steps.suffix(4) {
            XCTAssertEqual(step.gridToBatteryWatts, 800, accuracy: 0.001)
            XCTAssertEqual(step.batteryWatts, -800, accuracy: 0.001)
        }
        // 800 W × 0,25 h = 200 Wh = 2 points par pas.
        XCTAssertEqual(steps.last!.level, 28, accuracy: 0.001)
    }

    func testStopsAtTarget() {
        let steps = simulate(level: 77, target: 80, from: 23, count: 4)
        // 3 points = 300 Wh : 800 W au premier pas (2 points), 400 W au deuxième.
        XCTAssertEqual(steps[0].gridToBatteryWatts, 800, accuracy: 0.001)
        XCTAssertEqual(steps[1].gridToBatteryWatts, 400, accuracy: 0.001)
        XCTAssertEqual(steps[1].level, 80, accuracy: 0.001)
        XCTAssertEqual(steps[2].gridToBatteryWatts, 0, accuracy: 0.001)
        XCTAssertEqual(steps[3].level, 80, accuracy: 0.001)
    }

    func testTargetCappedByCeilingAndRaisedToFloor() {
        let capped = simulate(level: 89, ceiling: 90, target: 100, from: 23, count: 3)
        XCTAssertEqual(capped.last!.level, 90, accuracy: 0.001)
        // Visée sous la réserve : la batterie n'est remontée qu'à la réserve.
        let floored = simulate(level: 5, floor: 10, target: 0, from: 23, count: 6)
        XCTAssertEqual(floored.last!.level, 10, accuracy: 0.001)
    }

    func testHoldsTargetAndHomeGoesToGrid() {
        // Au niveau visé, la batterie ne se décharge pas : la maison prend le réseau.
        let steps = simulate(level: 80, target: 80, from: 23, count: 2, load: 500)
        XCTAssertEqual(steps[0].batteryWatts, 0, accuracy: 0.001)
        XCTAssertEqual(steps[0].gridWatts, 500, accuracy: 0.001)
        // Au-dessus, elle se décharge jusqu'au niveau visé seulement.
        let above = simulate(level: 81, target: 80, from: 23, count: 2, load: 800)
        XCTAssertEqual(above[0].batteryWatts, 400, accuracy: 0.001)
        XCTAssertEqual(above[0].level, 80, accuracy: 0.001)
        XCTAssertEqual(above[0].gridWatts, 400, accuracy: 0.001)
    }

    func testGridChargeIsNotSolarAndCountsAsImport() {
        // La simulation déduit la durée du pas de deux points au moins.
        let steps = simulate(level: 20, target: 80, from: 23, count: 2, load: 300)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].solarToBatteryWatts, 0, accuracy: 0.001)
        XCTAssertEqual(steps[0].gridImportWatts, 1100, accuracy: 0.001)
        let balance = EnergyForecast.balance(Array(steps.prefix(1)))
        XCTAssertEqual(balance.gridToBatteryWh, 200, accuracy: 0.001)
        XCTAssertEqual(balance.gridImportWh, 275, accuracy: 0.001)
        XCTAssertEqual(balance.solarToBatteryWh, 0, accuracy: 0.001)
    }

    func testCostUsesOffPeakPrice() {
        let steps = simulate(level: 20, target: 80, from: 23, count: 4)
        let cost = tariff.cost(steps.map { ($0.date, $0.gridImportWatts) }, calendar: paris)
        // 4 pas × 200 Wh = 0,8 kWh au prix creux.
        XCTAssertEqual(cost, 0.8 * 0.15, accuracy: 1e-9)
    }

    /// Pas ensoleillé en heures creuses : la charge solaire et la charge
    /// réseau se partagent le plafond de charge, elles ne s'additionnent pas.
    func testSolarChargeCountsAgainstChargeLimit() {
        let noon = Tariff(peakPrice: 0.25, offPeakPrice: 0.15, offPeakRanges: [.init(start: (12, 0), end: (14, 0))])
        func step(sun: Double) -> EnergyForecast.Step {
            let solar = (0..<2).map { SolarForecast.Point(date: paris(12).addingTimeInterval(Double($0) * 900), watts: sun) }
            return EnergyForecast.simulate(
                battery: .init(level: 20, floor: 10, ceiling: 100, outputLimit: nil),
                calibration: .init(capacityWh: 10_000), solar: solar, load: { _ in 200 },
                gridCharging: .init(tariff: noon, targetLevel: 80, watts: 800), calendar: paris)[0]
        }
        let partial = step(sun: 500)       // 300 W de surplus solaire
        XCTAssertEqual(partial.solarToBatteryWatts, 300, accuracy: 0.001)
        XCTAssertEqual(partial.gridToBatteryWatts, 500, accuracy: 0.001)
        XCTAssertEqual(-partial.batteryWatts, 800, accuracy: 0.001)
        let sunny = step(sun: 1500)        // 1300 W de surplus : le plafond est déjà dépassé
        XCTAssertEqual(sunny.gridToBatteryWatts, 0, accuracy: 0.001)
        XCTAssertEqual(sunny.solarToBatteryWatts, 1300, accuracy: 0.001)
    }

    func testWithoutOptionBaselineUnchanged() {
        let with = simulate(level: 50, target: 80, from: 12, count: 8, load: 400)
        let without = simulate(level: 50, target: 80, from: 12, count: 8, load: 400, charging: false)
        // En heures pleines, l'option ne change rien.
        XCTAssertEqual(with, without)
        let singlePrice = EnergyForecast.simulate(
            battery: .init(level: 50, floor: 10, ceiling: 100, outputLimit: nil),
            calibration: .init(capacityWh: 10_000), solar: night(from: 23, count: 4), load: { _ in 400 },
            gridCharging: .init(tariff: .single(0.2), targetLevel: 80, watts: 800), calendar: paris)
        XCTAssertTrue(singlePrice.allSatisfy { $0.gridToBatteryWatts == 0 })
    }
}
