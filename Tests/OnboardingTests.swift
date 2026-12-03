import XCTest
import ZendureCore

final class OnboardingTests: XCTestCase {
    func testShownWhenNothingIsConfigured() {
        XCTAssertTrue(Onboarding.shouldShow(deviceHosts: [], hasCloudKey: false, dismissed: false))
        XCTAssertTrue(Onboarding.shouldShow(deviceHosts: [""], hasCloudKey: false, dismissed: false))
        XCTAssertTrue(Onboarding.shouldShow(deviceHosts: ["  ", "\n"], hasCloudKey: false, dismissed: false))
    }

    func testNeverShownWhenALocalHostIsConfigured() {
        XCTAssertFalse(Onboarding.shouldShow(deviceHosts: ["192.168.1.20"], hasCloudKey: false, dismissed: false))
        XCTAssertFalse(Onboarding.shouldShow(deviceHosts: ["", " Zendure-SF.local "], hasCloudKey: false, dismissed: false))
    }

    func testNeverShownWhenACloudKeyIsStored() {
        XCTAssertFalse(Onboarding.shouldShow(deviceHosts: [], hasCloudKey: true, dismissed: false))
        XCTAssertFalse(Onboarding.shouldShow(deviceHosts: [""], hasCloudKey: true, dismissed: false))
    }

    func testDismissalWinsOverAnUnconfiguredInstall() {
        XCTAssertFalse(Onboarding.shouldShow(deviceHosts: [], hasCloudKey: false, dismissed: true))
    }

    func testKeychainIsNotReadWhenAHostIsConfigured() {
        var reads = 0
        func key() -> Bool { reads += 1; return false }
        _ = Onboarding.isConfigured(deviceHosts: ["10.0.0.2"], hasCloudKey: key())
        XCTAssertEqual(reads, 0)
        _ = Onboarding.isConfigured(deviceHosts: [], hasCloudKey: key())
        XCTAssertEqual(reads, 1)
    }

    func testDismissedKeyIsStable() {
        XCTAssertEqual(Onboarding.dismissedKey, "onboardingDismissed")
    }
}
