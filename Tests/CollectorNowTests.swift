import XCTest
@testable import ZendureCore

/// `/now` du collecteur : le JSON produit par `now_payload` (Python) se décode tel quel.
final class CollectorNowTests: XCTestCase {
    /// Sortie réelle de `now_payload` : 800 W solaires, 200 W en charge,
    /// 600 W sortis dont 150 W repartent au réseau (CT = −150).
    private let json = #"""
    {"ts": 1000, "age": 12, "solar": 800.0, "home": 450.0, "battery": -200.0, "soc": 64.0, "gridToHome": 0.0, "ct": -150, "outputHome": 600.0, "gridIn": 0.0, "packs": 2, "devices": [{"solar": 800.0, "outputHome": 600.0, "gridIn": 0.0, "packIn": 0.0, "packOut": 200.0, "soc": 64.0, "packs": 2}], "lastError": null}
    """#

    func testDecodesCollectorPayload() throws {
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(json.utf8))
        XCTAssertEqual(now.ts, 1000)
        XCTAssertEqual(now.age, 12)
        XCTAssertEqual(now.home, 450)
        XCTAssertEqual(now.battery, -200)
        XCTAssertEqual(now.ct, -150)
        XCTAssertEqual(now.devices.count, 1)
        XCTAssertEqual(now.devices[0].packs, 2)
        XCTAssertNil(now.lastError)
        XCTAssertEqual(try XCTUnwrap(now.exportToGrid), 150, accuracy: 0.001)
    }

    func testHomeMatchesEnergyMath() throws {
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(json.utf8))
        XCTAssertEqual(now.home, EnergyMath.homeTotal(ctTotal: -150, gridIn: 0, outputHome: 600))
    }

    func testMissingMeterLeavesGridUnknown() throws {
        let noMeter = json.replacingOccurrences(of: #""gridToHome": 0.0, "ct": -150"#,
                                                with: #""gridToHome": null, "ct": null"#)
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(noMeter.utf8))
        XCTAssertNil(now.ct)
        XCTAssertNil(now.gridToHome)
        XCTAssertNil(now.exportToGrid)
    }

    // MARK: - Réglages de la batterie (projections de l'iPhone)

    private func device(soc: Double, socMin: Double? = nil, socMax: Double? = nil, outputLimit: Double? = nil,
                        packTypes: [Int?]) -> CollectorNow.Device {
        CollectorNow.Device(solar: 0, outputHome: 0, gridIn: 0, packIn: 0, packOut: 0, soc: soc,
                            packs: packTypes.count, socMin: socMin, socMax: socMax,
                            outputLimit: outputLimit, packTypes: packTypes)
    }

    private func sample(soc: Double?, devices: [CollectorNow.Device]) -> CollectorNow {
        CollectorNow(ts: 0, age: 0, solar: 0, home: 0, battery: 0, soc: soc, gridToHome: nil, ct: nil,
                     outputHome: 0, gridIn: 0, packs: devices.reduce(0) { $0 + $1.packs },
                     devices: devices, lastError: nil)
    }

    func testDecodesBatterySettings() throws {
        let withSettings = json.replacingOccurrences(
            of: #""packs": 2}"#,
            with: #""packs": 2, "socMin": 10.0, "socMax": 95.0, "outputLimit": 800, "packTypes": [350, null]}"#)
        let device = try JSONDecoder().decode(CollectorNow.self, from: Data(withSettings.utf8)).devices[0]
        XCTAssertEqual(device.socMin, 10)
        XCTAssertEqual(device.socMax, 95)
        XCTAssertEqual(device.outputLimit, 800)
        XCTAssertEqual(device.packTypes, [350, nil])
    }

    func testOlderCollectorHasNoBatterySettings() throws {
        let device = try JSONDecoder().decode(CollectorNow.self, from: Data(json.utf8)).devices[0]
        XCTAssertNil(device.socMin)
        XCTAssertNil(device.socMax)
        XCTAssertNil(device.outputLimit)
        XCTAssertEqual(device.packTypes, [])
    }

    /// Un appareil : ses réglages et la capacité de ses packs, comme `DeviceState.combine`.
    func testSingleDeviceBatteryReading() throws {
        let reading = try XCTUnwrap(BatteryReading(collector: sample(soc: 64, devices: [
            device(soc: 64, socMin: 10, socMax: 95, outputLimit: 800, packTypes: [350, 500]),
        ])))
        XCTAssertEqual(reading, BatteryReading(electricLevel: 64, socMin: 10, socMax: 95, outputLimit: 800,
                                               batteryCapacityWh: 5280))
    }

    /// Plusieurs appareils : niveau pondéré du collecteur, tous les packs, réserve et
    /// plafond moyens pondérés par les packs, aucune limite de sortie.
    func testSeveralDevicesShareReserveAndCeiling() throws {
        let reading = try XCTUnwrap(BatteryReading(collector: sample(soc: 67, devices: [
            device(soc: 70, socMin: 10, socMax: 95, outputLimit: 800, packTypes: [350, 500]),
            device(soc: 64, socMin: 20, socMax: 90, outputLimit: 600, packTypes: [350]),
        ])))
        XCTAssertEqual(try XCTUnwrap(reading.socMin), 40.0 / 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.socMax), 280.0 / 3, accuracy: 0.001)
        XCTAssertNil(reading.outputLimit)
        XCTAssertEqual(reading.electricLevel, 67)
        XCTAssertEqual(reading.batteryCapacityWh, 7680)
    }

    func testUnknownPackOrNoDevice() {
        XCTAssertNil(BatteryReading(collector: sample(soc: 50, devices: [device(soc: 50, packTypes: [999])]))?
            .batteryCapacityWh)
        XCTAssertNil(BatteryReading(collector: sample(soc: nil, devices: [])))
    }
}
