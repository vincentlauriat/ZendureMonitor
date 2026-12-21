import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

@MainActor
final class PhoneModelTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "phone-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testURLAcceptsHostPortAndScheme() {
        XCTAssertEqual(CollectorClient.url(server: "pi.local:8897", path: "/now")?.absoluteString,
                       "http://pi.local:8897/now")
        XCTAssertEqual(CollectorClient.url(server: "http://pi.local:8897/", path: "/now")?.absoluteString,
                       "http://pi.local:8897/now")
        XCTAssertNil(CollectorClient.url(server: "", path: "/now"))
    }

    func testEmptyAddressIsNotConfigured() {
        let model = NowModel(defaults: defaults(), tokens: MemoryTokens().store)
        XCTAssertFalse(model.isConfigured)
        XCTAssertNil(model.client)
    }

    func testDemoHasNoClient() {
        let model = NowModel(defaults: defaults(), tokens: MemoryTokens().store)
        model.server = NowModel.demoServer
        XCTAssertTrue(model.isDemo)
        XCTAssertNil(model.client)
    }

    func testChangingAddressClearsShownData() async {
        let model = NowModel(defaults: defaults(), tokens: MemoryTokens().store)
        model.server = NowModel.demoServer
        await model.refresh()
        XCTAssertNotNil(model.now)
        model.server = "pi.local:8897"
        XCTAssertNil(model.now)
        XCTAssertNil(model.curves)
        XCTAssertEqual(model.status, .loading)
    }

    func testAddressIsPersisted() {
        let store = defaults()
        let model = NowModel(defaults: store, tokens: MemoryTokens().store)
        model.server = "pi.local:8897"
        XCTAssertEqual(NowModel(defaults: store, tokens: MemoryTokens().store).server, "pi.local:8897")
    }
}

final class PhoneLayoutTests: XCTestCase {
    func testTentOnlyForLowLandscape() {
        XCTAssertTrue(RootView.isTent(CGSize(width: 644, height: 382)))   // Duo fermé, paysage
        XCTAssertFalse(RootView.isTent(CGSize(width: 382, height: 644)))  // Duo fermé, portrait
        XCTAssertFalse(RootView.isTent(CGSize(width: 867, height: 553)))  // Duo ouvert
    }

    func testCollectorPayloadsDecode() throws {
        let totals = #"[{"day":"2026-12-20","solarWh":1200.5,"homeWh":5400,"chargedWh":800,"dischargedWh":900,"gridToHomeWh":300,"homeSlots":288,"gridSamples":5000,"matchedHomeWh":5400,"matchedGridWh":300,"matchedSlots":288}]"#
        let rows = try JSONDecoder().decode([DayTotals].self, from: Data(totals.utf8))
        XCTAssertEqual(rows.first?.selfSufficiency ?? 0, 1 - 300.0 / 5400, accuracy: 0.001)
        let health = #"{"ok":true,"devices":["a","b"],"ct":null,"lastSample":1797800000,"lastError":null,"lastRequest":1}"#
        let decoded = try JSONDecoder().decode(CollectorHealth.self, from: Data(health.utf8))
        XCTAssertEqual(decoded.devices.count, 2)
        XCTAssertNil(decoded.ct)
    }
}
