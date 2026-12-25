import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Faux serveur Zendure : chaque session de test porte le sien.
final class FakeZendure: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [(path: String, token: String?, body: [String: Any])] = []
    private var _logins = 0
    /// Jetons refusés, connexion refusée, panne de la connexion.
    var refusedTokens: Set<String> = []
    var refusesLogin = false
    var loginStatus = 200
    /// Appareils dont l'état est illisible, ou dont les courbes échouent.
    var unreadable: Set<String> = []
    var failingCurves: Set<String> = []
    var level = 50.0

    var logins: Int { lock.withLock { _logins } }
    var requests: [(path: String, token: String?, body: [String: Any])] { lock.withLock { _requests } }
    func count(_ suffix: String) -> Int { requests.filter { $0.path.hasSuffix(suffix) }.count }
    func forget() { lock.withLock { _requests = [] } }

    func answer(_ request: URLRequest, body: [String: Any]) -> (Int, Any) {
        let path = request.url!.path
        let token = request.value(forHTTPHeaderField: "Blade-Auth")?.replacingOccurrences(of: "bearer ", with: "")
        let login = lock.withLock { () -> Int in
            _requests.append((path, token, body))
            if path.hasSuffix("auth/app/token") { _logins += 1 }
            return _logins
        }
        func ok(_ data: Any) -> (Int, Any) { (200, ["code": 200, "success": true, "data": data]) }
        let refusal: (Int, Any) = (200, ["code": 401, "success": false, "data": NSNull(), "msg": "secret du serveur"])
        if path.hasSuffix("auth/app/token") {
            if loginStatus != 200 { return (loginStatus, [:]) }
            return refusesLogin ? refusal : ok(["accessToken": "jeton-\(login)", "serverNodeUrl": "https://node.zendure.tech/eu"])
        }
        if refusedTokens.contains(token ?? "") { return refusal }
        let device = "\(body["deviceId"] ?? "")"
        if path.hasSuffix("queryDeviceListByConsumerId") {
            return ok([["id": 1, "deviceName": "Garage", "modelName": "SolarFlow 2400 Pro"], ["id": 2, "modelName": "Hub 2000"],
                       ["id": 3, "modelName": "Smart Meter 3CT"]])
        }
        if path.hasSuffix("detail") {
            if device == "3" { return ok(["packNum": 0, "packDataList": [Any](), "electricLevel": 0]) }
            if unreadable.contains(device) { return ok(["packNum": 1]) }
            return ok(["solarInputPower": 500, "outputHomePower": 150, "packInputPower": 0, "outputPackPower": 350,
                       "gridInputPower": 0, "electricLevel": 80, "minSoc": 200, "socSet": 1000, "packNum": 2,
                       "updateTime": ISO8601DateFormatter().string(from: Date())])
        }
        let from = body["beginDate"] as? String ?? "", to = body["endDate"] as? String ?? ""
        if failingCurves.contains(device) { return (503, [:]) }
        if device == "3" { return ok(["solar": 0, "home": 0, "batteryInput": 0, "batteryOutput": 0, "data": [String: Any](), "energyVos": [Any]()]) }
        let stamps: [String]
        if body["type"] as? Int == 0 {
            stamps = (0..<1440).map { String(format: "%@ %02d:%02d", from, $0 / 60, $0 % 60) }
        } else {
            var date = DayKey.date(from: from)!
            var list: [String] = []
            while DayKey.string(from: date) <= to {
                list.append(DayKey.string(from: date))
                date = PeriodCalendar.calendar.date(byAdding: .day, value: 1, to: date)!
            }
            stamps = list
        }
        func series(_ value: Double) -> [[String: Any]] { stamps.map { ["dateTime": $0, "data": value] } }
        if path.hasSuffix("electric") { return ok(["energyVos": series(level)]) }
        let hours = body["type"] as? Int == 0 ? 24.0 : Double(stamps.count)
        return ok(["solar": 60 * hours, "home": 30 * hours, "batteryOutput": 20 * hours, "batteryInput": 10 * hours,
                   "data": ["1": series(10), "5": series(20), "14": series(30), "2": series(10), "3": series(30), "4": series(20)]])
    }

    func session() -> URLSession {
        let key = UUID().uuidString
        FakeZendureProtocol.register(self, key)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeZendureProtocol.self]
        config.httpAdditionalHeaders = [FakeZendureProtocol.header: key]
        return URLSession(configuration: config)
    }
}

final class FakeZendureProtocol: URLProtocol {
    static let header = "X-Fake"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: FakeZendure] = [:]
    static func register(_ server: FakeZendure, _ key: String) { lock.withLock { servers[key] = server } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let server = Self.lock.withLock { Self.servers[request.value(forHTTPHeaderField: Self.header) ?? ""] }!
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { data.append(contentsOf: buffer[..<read]) }
            stream.close()
        }
        let (status, json) = server.answer(request, body: (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class MemorySecrets: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    var all: [String: String] { lock.withLock { values } }
    var store: SecretStore {
        SecretStore(read: { key in self.lock.withLock { self.values[key] }.map { .found($0) } ?? .absent },
                    save: { value, key in self.lock.withLock { self.values[key] = value }; return true },
                    delete: { key in self.lock.withLock { self.values[key] = nil } })
    }
}

@MainActor
final class ZendureAccountTests: XCTestCase {
    private let server = FakeZendure()
    private let secrets = MemorySecrets()
    private let suite = "account-tests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var directory = FileManager.default.temporaryDirectory.appending(path: suite)
    private lazy var session = server.session()

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func account(_ id: String = "compte") -> ZendureAccount {
        ZendureAccount(id: id, secrets: secrets.store, defaults: defaults, urlSession: session, directory: directory)
    }

    private func signedIn() async throws -> ZendureAccount {
        let account = account()
        try await account.signIn(.init(account: "a@b.c", password: "mot-de-passe"))
        return account
    }

    private func model() -> NowModel {
        NowModel(defaults: defaults, tokens: MemoryTokens().store, secrets: secrets.store, makeAccount: { self.account($0) })
    }

    private func assertFails(_ expected: ZendureAccount.Failure, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("aucune erreur", line: line)
        } catch { XCTAssertEqual(error as? ZendureAccount.Failure, expected, "\(error)", line: line) }
    }

    func testLiveReading() async throws {
        let reading = try await signedIn().now()
        XCTAssertEqual(reading.now.solar, 1000)
        XCTAssertEqual(reading.now.home, 300)
        XCTAssertNil(reading.now.gridToHome)
        XCTAssertEqual(reading.batteries.map(\.model), ["SolarFlow 2400 Pro", "Hub 2000"], "le compteur n'est pas une batterie")
        XCTAssertEqual(reading.batteries.map(\.isVerified), [true, false])
        XCTAssertEqual(reading.silentDevices, 0)
        XCTAssertLessThan(reading.now.age, 5)
    }

    func testUnreadableBatteryDoesNotHideTheOthers() async throws {
        server.unreadable = ["2"]
        let reading = try await signedIn().now()
        XCTAssertEqual(reading.now.solar, 500)
        XCTAssertEqual(reading.silentDevices, 1)
        XCTAssertNil(reading.batteries.last?.device)
        server.unreadable = ["1", "2"]
        let account = account()
        await assertFails(.unexpected) { _ = try await account.now() }
    }

    /// Plusieurs écrans reçoivent un refus en même temps : une seule reconnexion.
    func testExpiredTokenIsRenewedOnceForEveryone() async throws {
        let account = try await signedIn()
        _ = try await account.now()
        server.refusedTokens = ["jeton-1"]
        async let live = account.now()
        async let day = account.day("2026-06-15")
        async let totals = account.totals(from: "2026-06-01", to: "2026-06-07")
        _ = try await (live, day, totals)
        XCTAssertEqual(server.logins, 2)
        let next = self.account()
        _ = try await next.now()
        XCTAssertEqual(server.logins, 2, "le widget reprend le jeton gardé")
    }

    func testRefusedPasswordIsNeverSentAgain() async throws {
        _ = try await signedIn()
        server.refusedTokens = ["jeton-1"]
        server.refusesLogin = true
        let account = account()
        await assertFails(.signInRequired) { _ = try await account.now() }
        await assertFails(.signInRequired) { _ = try await account.now() }
        let widget = self.account()
        await assertFails(.signInRequired) { _ = try await widget.now() }
        XCTAssertEqual(server.logins, 2, "une seule tentative, app et widget confondus")
        XCTAssertTrue(model().account == nil)
        server.refusesLogin = false
        try await account.signIn(.init(account: "a@b.c", password: "nouveau"))
        _ = try await account.now()
    }

    /// Une panne de Zendure ne fait pas ressaisir le mot de passe.
    func testOutageIsNotARefusal() async throws {
        _ = try await signedIn()
        server.refusedTokens = ["jeton-1"]
        server.loginStatus = 503
        let account = account()
        await assertFails(.http(503)) { _ = try await account.now() }
        server.loginStatus = 200
        _ = try await account.now()
    }

    /// Un jeton tout neuf refusé arrête tout au lieu de tourner en rond.
    func testFreshTokenRefused() async throws {
        _ = try await signedIn()
        server.refusedTokens = ["jeton-1", "jeton-2", "jeton-3"]
        let account = account()
        await assertFails(.signInRequired) { _ = try await account.now() }
        XCTAssertEqual(server.logins, 2)
    }

    func testDayIsReadOnceAndKept() async throws {
        let account = try await signedIn()
        async let first = account.day("2026-06-15")
        async let second = account.day("2026-06-15")
        let (one, two) = try await (first, second)
        XCTAssertEqual(one, two)
        XCTAssertEqual(server.count("energy"), 2, "une fois par batterie, le compteur exclu")
        XCTAssertEqual(one?.totals.solarWh, 2880)
        XCTAssertEqual(one?.curves.solar.means[0], 120)
        XCTAssertEqual(one?.silentDevices, 0)
        server.forget()
        let kept = try await self.account().day("2026-06-15")
        XCTAssertEqual(kept, one)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testTodayIsNotKeptOnDisk() async throws {
        let today = DayKey.string(from: Date())
        _ = try await signedIn().day(today)
        server.forget()
        _ = try await account().day(today)
        XCTAssertEqual(server.count("energy"), 2)
    }

    /// Une batterie en échec : ni somme partielle, ni jour gardé.
    func testFailedBatteryIsNotASmallerDay() async throws {
        let account = try await signedIn()
        server.failingCurves = ["2"]
        await assertFails(.http(503)) { _ = try await account.day("2026-06-15") }
        server.failingCurves = []
        let day = try await account.day("2026-06-15")
        XCTAssertEqual(day?.totals.solarWh, 2880)
    }

    func testEmptyDay() async throws {
        server.level = 0
        let day = try await signedIn().day("2026-06-15")
        XCTAssertNil(day)
    }

    func testYearIsReadByMonth() async throws {
        let account = try await signedIn()
        let totals = try await account.totals(from: "2025-01-01", to: "2025-12-31")
        XCTAssertEqual(totals.days.count, 365)
        XCTAssertEqual(totals.hidden, [])
        XCTAssertEqual(totals.days["2025-02-28"]?.solarWh, 120)
        XCTAssertEqual(server.count("energy"), 24)
        XCTAssertEqual(ZendureAccount.chunks(from: "2026-06-29", to: "2026-07-05").count, 1)
        XCTAssertEqual(ZendureAccount.chunks(from: "2026-01-01", to: "2026-03-05").map(\.to), ["2026-01-31", "2026-02-28", "2026-03-05"])
        server.forget()
        _ = try await self.account().totals(from: "2025-01-01", to: "2025-12-31")
        XCTAssertTrue(server.requests.isEmpty)
    }

    /// Tout est effacé, et une requête encore en route n'écrit plus rien.
    func testSignOutErasesEverything() async throws {
        let account = try await signedIn()
        _ = try await account.day("2026-06-15")
        let running = Task { try await account.totals(from: "2025-01-01", to: "2025-12-31") }
        await account.signOut()
        _ = try? await running.value
        XCTAssertTrue(secrets.all.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "compte").path))
        do {
            _ = try await account.now()
            XCTFail("un compte fermé ne lit plus rien")
        } catch {}
    }

    // MARK: - Modèle

    func testModelSignsInAndOut() async throws {
        defaults.set("pi.local:8897", forKey: SharedStore.serverKey)
        let model = model()
        XCTAssertEqual(model.sourceKind, .collector)
        try await model.signIn(account: " a@b.c ", password: "mot-de-passe")
        XCTAssertEqual(model.sourceKind, .account)
        XCTAssertFalse(model.measuresWholeHome)
        await model.refresh()
        XCTAssertEqual(model.status, .live)
        XCTAssertEqual(model.now?.solar, 1000)
        XCTAssertNotNil(model.curves)
        XCTAssertNil(model.selfSufficiency)
        XCTAssertNil(model.client)

        XCTAssertEqual(self.model().sourceKind, .account, "retrouvé au lancement suivant")
        let plain = defaults.dictionaryRepresentation().filter { "\($0.value)".contains("a@b.c") || "\($0.value)".contains("mot-de-passe") }
        XCTAssertTrue(plain.isEmpty, "rien de personnel hors du trousseau")

        await model.signOut()
        XCTAssertEqual(model.status, .notConfigured)
        XCTAssertNil(model.now)
        model.choose(.collector)
        XCTAssertEqual(model.sourceID, "pi.local:8897", "l'adresse du collecteur est restée")
    }

    func testRefusedSignInChangesNothing() async {
        defaults.set("pi.local:8897", forKey: SharedStore.serverKey)
        server.refusesLogin = true
        let model = model()
        await assertFails(.signInRequired) { try await model.signIn(account: "a@b.c", password: "faux") }
        XCTAssertEqual(model.sourceKind, .collector)
        XCTAssertTrue(secrets.all.isEmpty)
    }

    func testRefusalAsksToSignInAgain() async throws {
        let model = model()
        try await model.signIn(account: "a@b.c", password: "mot-de-passe")
        server.refusedTokens = ["jeton-1"]
        server.refusesLogin = true
        await model.refresh()
        XCTAssertEqual(model.status, .accountError("Reconnecte-toi à ton compte Zendure dans Réglages."))
        XCTAssertTrue(model.needsSignIn)
    }

    func testProjectionsNeedACollector() async throws {
        let model = model()
        try await model.signIn(account: "a@b.c", password: "mot-de-passe")
        let projections = ProjectionsModel()
        await projections.update(source: model)
        XCTAssertEqual(projections.status, .needsCollector)
    }

    func testWidgetNeverCallsItConsumption() async throws {
        let account = try await signedIn()
        let entry = await PhoneWidgetLoader.entry(date: .now, address: "compte", defaults: defaults, wholeHome: false) {
            try await account.now().now
        }
        guard case .sample(let sample) = entry.content else { return XCTFail("\(entry.content)") }
        XCTAssertEqual(sample.grid, .unknown)
        XCTAssertEqual(sample.home, 300)
    }
}
