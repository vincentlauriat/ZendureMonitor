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
        let model = NowModel(defaults: defaults())
        XCTAssertFalse(model.isConfigured)
        XCTAssertNil(model.client)
    }

    func testDemoHasNoClient() {
        let model = NowModel(defaults: defaults())
        model.server = NowModel.demoServer
        XCTAssertTrue(model.isDemo)
        XCTAssertNil(model.client)
    }

    func testChangingAddressClearsShownData() async {
        let model = NowModel(defaults: defaults())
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
        let model = NowModel(defaults: store)
        model.server = "pi.local:8897"
        XCTAssertEqual(NowModel(defaults: store).server, "pi.local:8897")
    }
}
