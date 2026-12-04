import XCTest

/// Détection de « session takeover » MQTT : le broker coupe la connexion
/// moins de 10 s après chaque connexion réussie, trois fois de suite.
final class CloudTakeoverTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var service = CloudService(now: { [unowned self] in self.now })

    /// Connexion puis coupure `after` secondes plus tard ; renvoie le verdict.
    private func drop(after seconds: TimeInterval) -> Bool {
        service.noteConnected()
        now += seconds
        return service.noteDisconnected()
    }

    func testThirdRapidDropIsSuspectedTakeover() {
        XCTAssertFalse(drop(after: 9.9))
        XCTAssertFalse(drop(after: 9.9))
        XCTAssertTrue(drop(after: 9.9))
        XCTAssertTrue(drop(after: 1), "reste suspect tant que les coupures rapides s'enchaînent")
    }

    func testDropAtTenSecondsIsNotRapidAndResetsTheStreak() {
        XCTAssertFalse(drop(after: 9.9))
        XCTAssertFalse(drop(after: 9.9))
        XCTAssertFalse(drop(after: 10), "10 s pile : connexion considérée comme stable")
        XCTAssertFalse(drop(after: 1))
        XCTAssertFalse(drop(after: 1))
        XCTAssertTrue(drop(after: 1))
    }

    func testDisconnectWithoutConnectResetsTheStreak() {
        XCTAssertFalse(drop(after: 1))
        XCTAssertFalse(drop(after: 1))
        XCTAssertFalse(service.noteDisconnected(), "échec de connexion : pas une session éjectée")
        XCTAssertFalse(drop(after: 1))
    }
}
