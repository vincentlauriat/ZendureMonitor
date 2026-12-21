import XCTest
import ZendureCore

final class InstallationSettingsTests: XCTestCase {
    private let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    private func make(gain: Double = 1.23456) -> InstallationSettings {
        let array = PanelArray(id: id, name: "Toit", peakWatts: 1800, azimuth: 170, tilt: 25,
                               placement: .init(latitude: 12.345678, longitude: 6.543210, height: 6))
        let profile = Shading.Profile(horizons: [Array(repeating: 12.345, count: 360)])
        return InstallationSettings(latitude: 12.345678, longitude: -6.543210, arrays: [array],
                                    correction: SolarCorrection(gain: gain, shading: [id: profile]),
                                    updatedAt: Date(timeIntervalSince1970: 1_000.9))
    }

    func testLocationIsRoundedAndPlacementIsNotShared() {
        let settings = make()
        XCTAssertEqual(settings.latitude, 12.35)
        XCTAssertEqual(settings.longitude, -6.54)
        XCTAssertNil(settings.arrays[0].placement)
        XCTAssertEqual(settings.arrays[0].peakWatts, 1800)
        XCTAssertEqual(settings.solarGain, 1.235)
        XCTAssertEqual(settings.shading[id.uuidString]?[0][0], 12.3)
        XCTAssertEqual(settings.version, InstallationSettings.currentVersion)
    }

    func testJSONIsAnObjectAndRoundTrips() throws {
        let settings = make()
        let data = try settings.encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["updatedAt"] as? Double, 1_000)
        XCTAssertNotNil((object["shading"] as? [String: Any])?[id.uuidString])
        XCTAssertLessThan(data.count, 64 * 1024)
        XCTAssertEqual(InstallationSettings.decode(data), settings)
    }

    func testCorrectionComesBackKeyedByArray() {
        let correction = make().correction
        XCTAssertEqual(correction.gain, 1.235)
        XCTAssertEqual(correction.shading[id]?.horizons.first?.count, 360)
    }

    func testUnknownVersionOrGarbageIsRejected() throws {
        var newer = make()
        newer.version = 2
        XCTAssertNil(InstallationSettings.decode(try newer.encoded()))
        XCTAssertNil(InstallationSettings.decode(Data("{}".utf8)))
        XCTAssertNil(InstallationSettings.decode(Data("nope".utf8)))
    }

    func testContentComparisonIgnoresDateAndSeparatesGain() {
        var later = make()
        later.updatedAt += 3600
        XCTAssertTrue(make().hasSameContent(as: later))
        XCTAssertFalse(make().hasSameContent(as: make(gain: 1.3)))
        XCTAssertTrue(make().differsOnlyByGain(from: make(gain: 1.3)))
        var moved = make()
        moved.latitude = 1
        XCTAssertFalse(make().differsOnlyByGain(from: moved))
    }
}
