import AppKit
import SwiftUI
import XCTest
import ZendureCore

/// Tests de caractérisation de Monitor : chaque test fige une règle du
/// comportement actuel (v2.5.2) avant le refactor. Aucune attente en temps
/// réel : horloge factice, réseau factice, UserDefaults de suite jetable,
/// notifications / widgets / trousseau factices.
@MainActor
final class MonitorBehaviourTests: XCTestCase {

    // MARK: - Doublures

    final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
        func advance(_ seconds: TimeInterval) { now += seconds }
    }

    final class FakeNotifier: Notifier {
        var sent: [(id: String, title: String, body: String)] = []
        var authorizationRequests = 0
        var denied = false
        var ids: [String] { sent.map(\.id) }
        func count(_ id: String) -> Int { ids.filter { $0 == id }.count }

        func add(identifier: String, title: String, body: String) {
            sent.append((identifier, title, body))
        }
        func requestAuthorization() { authorizationRequests += 1 }
        func fetchAuthorizationDenied(_ completion: @escaping (Bool) -> Void) { completion(denied) }
    }

    final class FakeWidgets: WidgetReloader {
        var reloads = 0
        var snapshots = 0
        func writeSnapshot(_ snapshot: WidgetSnapshot) { snapshots += 1 }
        func reloadAllTimelines() { reloads += 1 }
    }

    /// URL → (corps, statut) ou erreur ; toute URL inconnue expire.
    final class FakeTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var routes: [String: Result<(Data, Int), Error>] = [:]
        private var log: [URLRequest] = []

        func set(_ url: String, json: String, status: Int = 200) {
            lock.withLock { routes[url] = .success((Data(json.utf8), status)) }
        }
        func fail(_ url: String) {
            lock.withLock { routes[url] = .failure(URLError(.timedOut)) }
        }
        func count(_ url: String) -> Int {
            lock.withLock { log.filter { $0.url?.absoluteString == url }.count }
        }
        var requests: [URLRequest] { lock.withLock { log } }

        func data(from url: URL) async throws -> (Data, URLResponse) {
            try respond(URLRequest(url: url))
        }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            try respond(request)
        }
        private(set) var withoutRedirects = 0
        func dataWithoutRedirects(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.withLock { withoutRedirects += 1 }
            return try respond(request)
        }
        private func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
            let url = request.url!
            let route: Result<(Data, Int), Error>? = lock.withLock {
                log.append(request)
                return routes[url.absoluteString]
            }
            switch route {
            case .success(let (data, status))?:
                return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
            case .failure(let error)?:
                throw error
            case nil:
                throw URLError(.timedOut)
            }
        }
    }

    final class FakeCredentials: CredentialStore {
        var items: [String: String] = [:]
        func read(account: String) -> String? { items[account] }
        func save(_ value: String, account: String) { items[account] = value }
        func delete(account: String) { items[account] = nil }
    }

    // MARK: - Fixture

    /// Midi UTC au solstice : soleil haut (≈ 68° à 45° N) et jour local
    /// identique quel que soit le fuseau de la machine de test.
    private let t0 = ISO8601DateFormatter().date(from: "2026-06-21T12:00:00Z")!

    private var clock: Clock!
    private var defaults: UserDefaults!
    private var transport: FakeTransport!
    private var notifier: FakeNotifier!
    private var widgets: FakeWidgets!
    private var credentials: FakeCredentials!
    /// Durées demandées à l'attente injectée (aucune attente réelle).
    private var sleeps: [Duration] = []

    /// Prépare les doublures ; `seed` remplit les réglages AVANT l'init de Monitor.
    private func makeMonitor(_ seed: (UserDefaults) -> Void = { _ in }) -> Monitor {
        let suite = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        seed(defaults)
        self.defaults = defaults
        clock = Clock(t0)
        transport = FakeTransport()
        notifier = FakeNotifier()
        widgets = FakeWidgets()
        credentials = FakeCredentials()
        let clock = clock!
        sleeps = []
        // Magasin d'énergie jetable, supprimé après les écritures en cours.
        let storeRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZendureMonitor-energy-\(UUID().uuidString)", isDirectory: true)
        let monitor = Monitor(defaults: defaults, transport: transport, now: { clock.now },
                              sleep: { [weak self] in self?.sleeps.append($0) },
                              notifier: notifier, widgets: widgets, credentials: credentials,
                              energyStore: EnergyStore(root: storeRoot), startLoops: false)
        addTeardownBlock { @MainActor in
            await monitor.energyStoreSettled()
            try? FileManager.default.removeItem(at: storeRoot)
        }
        return monitor
    }

    /// Monitor en mode Cloud, session « live » avec les appareils donnés.
    private func makeCloudMonitor(devices keys: [String],
                                  _ seed: (UserDefaults) -> Void = { _ in }) -> Monitor {
        let monitor = makeMonitor { defaults in
            defaults.set("cloud", forKey: "connectionMode")
            seed(defaults)
        }
        monitor.cloudPhase = .live
        monitor.cloudDevices = keys.map {
            ZendureDevice(deviceKey: $0, productKey: "p", productModel: nil,
                          deviceName: "Device \($0)", snNumber: "SN-\($0)", ip: nil)
        }
        return monitor
    }

    /// Rapport cloud daté de l'horloge factice (sauf `at`).
    private func feed(_ monitor: Monitor, _ key: String, solar: Double = 500, home: Double = 200,
                      soc: Double = 50, grid: Double = 0, at date: Date? = nil) {
        var state = CloudDeviceState()
        state.solarInputPower = solar
        state.outputHomePower = home
        state.electricLevel = soc
        state.gridInputPower = grid
        state.lastUpdate = date ?? clock.now
        monitor.cloudStates[key] = state
    }

    private func report(sn: String = "SN-A", solar: Double = 500, home: Double = 200, soc: Double = 50) -> String {
        #"{"sn":"\#(sn)","properties":{"solarInputPower":\#(solar),"outputHomePower":\#(home),"electricLevel":\#(soc)}}"#
    }

    private func url(_ host: String) -> String { "http://\(host)/properties/report" }

    private func dayKey(_ offset: Int) -> String {
        Monitor.dayKey(Calendar.current.date(byAdding: .day, value: offset, to: t0)!)
    }

    // MARK: - Smart CT via Home Assistant

    private let haState = "http://ha.local:8123/api/states/sensor.smart_ct_reseau"

    func testSmartCTSourceDefaultsToDirectAndKeepsHostLabel() {
        let monitor = makeMonitor { $0.set("192.168.68.20", forKey: "ctHost") }
        XCTAssertEqual(monitor.ctSource, .direct)
        XCTAssertEqual(monitor.homeAssistantCTEntity, HomeAssistantCT.defaultEntity)
        XCTAssertTrue(monitor.ctConfigured)
        XCTAssertEqual(monitor.ctSourceLabel, "192.168.68.20")
    }

    func testSmartCTViaHomeAssistantSendsBearerTokenAndNeverTouchesTheMeter() async throws {
        let monitor = makeMonitor {
            $0.set("homeAssistant", forKey: "ctSource")
            $0.set("http://ha.local:8123", forKey: "homeAssistantURL")
            $0.set("192.168.68.20", forKey: "ctHost")
        }
        monitor.saveHomeAssistantToken("  secret  ")
        transport.set(haState, json: #"{"state": "-42", "attributes": {"unit_of_measurement": "W"}}"#)

        let result = await monitor.testSmartCTViaHomeAssistant(url: monitor.homeAssistantURL,
                                                               entity: monitor.homeAssistantCTEntity)
        XCTAssertEqual(try result.get().totalPower, -42)
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(transport.count(url("192.168.68.20")), 0, "le compteur ne doit pas être sollicité")
        XCTAssertTrue(monitor.ctConfigured)
    }

    func testSmartCTViaHomeAssistantWithoutTokenFailsWithoutRequest() async {
        let monitor = makeMonitor {
            $0.set("homeAssistant", forKey: "ctSource")
            $0.set("http://ha.local:8123", forKey: "homeAssistantURL")
        }
        let result = await monitor.testSmartCTViaHomeAssistant(url: monitor.homeAssistantURL,
                                                               entity: monitor.homeAssistantCTEntity)
        guard case .failure(ZendureError.noHomeAssistantToken) = result else {
            return XCTFail("attendu noHomeAssistantToken, obtenu \(result)")
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testSmartCTViaHomeAssistantMaps401ToUnauthorized() async {
        let monitor = makeMonitor {
            $0.set("homeAssistant", forKey: "ctSource")
            $0.set("http://ha.local:8123", forKey: "homeAssistantURL")
        }
        monitor.saveHomeAssistantToken("bad")
        transport.set(haState, json: #"{"message": "Unauthorized"}"#, status: 401)
        let result = await monitor.testSmartCTViaHomeAssistant(url: monitor.homeAssistantURL,
                                                               entity: monitor.homeAssistantCTEntity)
        guard case .failure(ZendureError.homeAssistantUnauthorized) = result else {
            return XCTFail("attendu homeAssistantUnauthorized, obtenu \(result)")
        }
    }

    func testHomeAssistantModeIsNotConfiguredWithoutToken() {
        let monitor = makeMonitor {
            $0.set("homeAssistant", forKey: "ctSource")
            $0.set("http://ha.local:8123", forKey: "homeAssistantURL")
        }
        XCTAssertFalse(monitor.ctConfigured)
        monitor.saveHomeAssistantToken("t")
        XCTAssertTrue(monitor.ctConfigured)
        XCTAssertTrue(monitor.hasHomeAssistantToken)
    }

    func testHomeAssistantTestUsesTypedTokenBeforeSaving() async throws {
        let monitor = makeMonitor()
        transport.set(haState, json: #"{"state": "7", "attributes": {"unit_of_measurement": "W"}}"#)
        let result = await monitor.testSmartCTViaHomeAssistant(url: "http://ha.local:8123",
                                                               entity: "sensor.smart_ct_reseau", token: " typed ")
        XCTAssertEqual(try result.get().totalPower, 7)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer typed")
        XCTAssertFalse(monitor.hasHomeAssistantToken, "tester n'enregistre pas le jeton")
    }

    func testHomeAssistantRedirectIsAnError() async {
        let monitor = makeMonitor()
        monitor.saveHomeAssistantToken("t")
        transport.set(haState, json: "", status: 302)
        let result = await monitor.testSmartCTViaHomeAssistant(url: "http://ha.local:8123", entity: "sensor.smart_ct_reseau")
        guard case .failure(ZendureError.homeAssistantRedirect) = result else {
            return XCTFail("attendu homeAssistantRedirect, obtenu \(result)")
        }
    }

    func testHomeAssistantTokenIsReadFromKeychainOnceAtLaunch() {
        let monitor = makeMonitor()
        XCTAssertNil(monitor.loadHomeAssistantToken())
        credentials.items[KeychainHelper.homeAssistantTokenAccount] = "late"
        XCTAssertNil(monitor.loadHomeAssistantToken(), "pas de relecture du trousseau à chaque poll")
    }

    func testHomeAssistantTokenIsStoredInCredentialsNotDefaults() {
        let monitor = makeMonitor()
        monitor.saveHomeAssistantToken("tok")
        XCTAssertEqual(credentials.items[KeychainHelper.homeAssistantTokenAccount], "tok")
        XCTAssertNil(defaults.string(forKey: "homeAssistantToken"))
        monitor.saveHomeAssistantToken("")
        XCTAssertNil(monitor.loadHomeAssistantToken())
    }

    // MARK: - Init : normalisations et migration

    func testPollIntervalBelow2IsNormalisedTo5WithoutRewritingStorage() {
        let monitor = makeMonitor { $0.set(1.5, forKey: "pollInterval") }
        XCTAssertEqual(monitor.pollInterval, 5)
        XCTAssertEqual(defaults.double(forKey: "pollInterval"), 1.5, "didSet ne se déclenche pas dans init")
    }

    func testPollIntervalOf2IsKept() {
        XCTAssertEqual(makeMonitor { $0.set(2.0, forKey: "pollInterval") }.pollInterval, 2)
    }

    func testUnreachableMinutesBelow5IsNormalisedTo10WithoutRewritingStorage() {
        let monitor = makeMonitor { $0.set(4.0, forKey: "unreachableMinutes") }
        XCTAssertEqual(monitor.unreachableMinutes, 10)
        XCTAssertEqual(defaults.double(forKey: "unreachableMinutes"), 4)
    }

    func testUnreachableMinutesOf5IsKept() {
        XCTAssertEqual(makeMonitor { $0.set(5.0, forKey: "unreachableMinutes") }.unreachableMinutes, 5)
    }

    func testLegacyDeviceHostIsMigratedAndMaterialised() {
        let monitor = makeMonitor { $0.set("192.168.1.10", forKey: "deviceHost") }
        XCTAssertEqual(monitor.deviceHosts, ["192.168.1.10"])
        XCTAssertEqual(defaults.stringArray(forKey: "deviceHosts"), ["192.168.1.10"])
    }

    func testBlankLegacyDeviceHostIsNotMigrated() {
        let monitor = makeMonitor { $0.set("  ", forKey: "deviceHost") }
        XCTAssertEqual(monitor.deviceHosts, [])
        XCTAssertNil(defaults.stringArray(forKey: "deviceHosts"))
    }

    func testExistingDeviceHostsWinOverLegacyKey() {
        let monitor = makeMonitor {
            $0.set("old", forKey: "deviceHost")
            $0.set(["a", "b"], forKey: "deviceHosts")
        }
        XCTAssertEqual(monitor.deviceHosts, ["a", "b"])
    }

    func testSettingDeviceHostsWritesLegacyKeyWithFirstHost() {
        let monitor = makeMonitor()
        monitor.deviceHosts = ["a", "b"]
        XCTAssertEqual(defaults.string(forKey: "deviceHost"), "a")
        XCTAssertEqual(defaults.stringArray(forKey: "deviceHosts"), ["a", "b"])
        monitor.deviceHosts = []
        XCTAssertEqual(defaults.string(forKey: "deviceHost"), "")
    }

    func testDisabledLoopsSkipLaunchAuthorizationRequest() {
        _ = makeMonitor()   // alertes par défaut actives
        XCTAssertEqual(notifier.authorizationRequests, 0)
    }

    // MARK: - Hôte de secours

    private func makeFallbackMonitor() -> Monitor {
        let monitor = makeMonitor {
            $0.set(["A"], forKey: "deviceHosts")
            $0.set("B", forKey: "fallbackHost")
        }
        transport.fail(url("A"))
        transport.set(url("B"), json: report())
        return monitor
    }

    func testFallbackAnswersWhenPrimaryFails() async {
        let monitor = makeFallbackMonitor()
        await monitor.refresh()
        XCTAssertTrue(monitor.usingFallback)
        XCTAssertNil(monitor.lastError)
        XCTAssertEqual(monitor.devices.first?.host, "B")
    }

    func testFallbackIsStickyFor119Seconds() async {
        let monitor = makeFallbackMonitor()
        await monitor.refresh()
        XCTAssertEqual(transport.count(url("A")), 1)
        clock.advance(119)
        await monitor.refresh()
        XCTAssertEqual(transport.count(url("A")), 1, "principal pas retenté avant 120 s")
        XCTAssertEqual(transport.count(url("B")), 2)
    }

    func testPrimaryIsRetriedAfter120Seconds() async {
        let monitor = makeFallbackMonitor()
        await monitor.refresh()
        clock.advance(120)
        await monitor.refresh()
        XCTAssertEqual(transport.count(url("A")), 2)
    }

    func testPrimaryAnsweringClearsUsingFallback() async {
        let monitor = makeFallbackMonitor()
        await monitor.refresh()
        transport.set(url("A"), json: report())
        clock.advance(120)
        await monitor.refresh()
        XCTAssertFalse(monitor.usingFallback)
        XCTAssertEqual(monitor.devices.first?.host, "A")
    }

    // MARK: - Bascule automatique local ⇄ cloud

    private func makeAutoSwitchMonitor(cloudKey: Bool = true, autoSwitch: Bool = true) -> Monitor {
        let monitor = makeMonitor {
            $0.set(["A"], forKey: "deviceHosts")
            $0.set(autoSwitch, forKey: "autoSwitchMode")
        }
        if cloudKey { credentials.items[KeychainHelper.cloudKeyAccount] = "token" }
        transport.fail(url("A"))
        return monitor
    }

    func testOneLocalFailureDoesNotSwitchToCloud() async {
        let monitor = makeAutoSwitchMonitor()
        await monitor.refresh()
        XCTAssertEqual(monitor.connectionMode, .local)
        XCTAssertFalse(monitor.autoSwitchedToCloud)
    }

    func testTwoLocalFailuresSwitchToCloudWhenCloudKeyExists() async {
        let monitor = makeAutoSwitchMonitor()
        await monitor.refresh()
        await monitor.refresh()
        XCTAssertEqual(monitor.connectionMode, .cloud)
        XCTAssertTrue(monitor.autoSwitchedToCloud)
        XCTAssertEqual(defaults.string(forKey: "connectionMode"), "cloud")
    }

    func testNoSwitchWithoutCloudKey() async {
        let monitor = makeAutoSwitchMonitor(cloudKey: false)
        for _ in 0..<3 { await monitor.refresh() }
        XCTAssertEqual(monitor.connectionMode, .local)
    }

    func testNoSwitchWhenAutoSwitchDisabled() async {
        let monitor = makeAutoSwitchMonitor(autoSwitch: false)
        for _ in 0..<3 { await monitor.refresh() }
        XCTAssertEqual(monitor.connectionMode, .local)
    }

    func testLocalProbeNotBefore60Seconds() async {
        let monitor = makeAutoSwitchMonitor()
        await monitor.refresh()
        await monitor.refresh()
        transport.set(url("A"), json: report())
        clock.advance(59)
        await monitor.refresh()
        XCTAssertEqual(transport.count(url("A")), 2, "pas de sonde avant 60 s")
        XCTAssertEqual(monitor.connectionMode, .cloud)
    }

    func testLocalProbeAt60SecondsSwitchesBackToLocal() async {
        let monitor = makeAutoSwitchMonitor()
        await monitor.refresh()
        await monitor.refresh()
        transport.set(url("A"), json: report())
        clock.advance(60)
        await monitor.refresh()
        XCTAssertEqual(monitor.connectionMode, .local)
        XCTAssertFalse(monitor.autoSwitchedToCloud)
        XCTAssertNil(monitor.lastError, "le même poll relit ensuite en local")
    }

    // MARK: - Cloud : péremption par appareil

    func testCloudReadingFreshAt179Seconds() throws {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1", at: t0)
        clock.advance(179)
        let readings = try monitor.cloudReadings()
        XCTAssertNotNil(readings[0].state)
    }

    func testCloudReadingStaleAt180Seconds() throws {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1", at: t0)
        clock.advance(180)
        let readings = try monitor.cloudReadings()
        XCTAssertNil(readings[0].state)
        guard case .cloudStale? = readings[0].error as? ZendureError else {
            return XCTFail("attendu cloudStale, obtenu \(String(describing: readings[0].error))")
        }
    }

    func testCloudStalenessIsPerDevice() async {
        let monitor = makeCloudMonitor(devices: ["K1", "K2"])
        feed(monitor, "K1")
        feed(monitor, "K2", at: t0 - 180)
        await monitor.refresh()
        XCTAssertNotNil(monitor.state)
        XCTAssertNotNil(monitor.devices[0].state)
        XCTAssertNil(monitor.devices[1].state)
    }

    func testCloudFailedPhaseSetsLastError() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        monitor.cloudPhase = .failed("boom")
        await monitor.refresh()
        XCTAssertNotNil(monitor.lastError)
    }

    // MARK: - Totaux partiels

    func testPartialMessageWhenOneOfTwoDevicesAnswers() async {
        let monitor = makeMonitor { $0.set(["A", "B"], forKey: "deviceHosts") }
        transport.set(url("A"), json: report(solar: 300))
        transport.fail(url("B"))
        await monitor.refresh()
        let message = monitor.partialMessage ?? ""
        XCTAssertTrue(message.hasPrefix("1 "), message)
        XCTAssertTrue(message.contains(" 2 "), message)
        XCTAssertEqual(monitor.state?.solarInputPower, 300)
        XCTAssertNil(monitor.lastError)
    }

    func testNoPartialMessageWhenAllDevicesAnswer() async {
        let monitor = makeMonitor { $0.set(["A", "B"], forKey: "deviceHosts") }
        transport.set(url("A"), json: report(sn: "SA", solar: 300))
        transport.set(url("B"), json: report(sn: "SB", solar: 200))
        await monitor.refresh()
        XCTAssertNil(monitor.partialMessage)
        XCTAssertEqual(monitor.state?.solarInputPower, 500)
    }

    // MARK: - Chemin d'erreur

    func testErrorKeepsLastValuesAndSetsLastError() async {
        let monitor = makeCloudMonitor(devices: ["K1", "K2"])
        feed(monitor, "K1", solar: 700)
        await monitor.refresh()
        XCTAssertNotNil(monitor.partialMessage)
        monitor.cloudPhase = .failed("boom")
        await monitor.refresh()
        XCTAssertEqual(monitor.state?.solarInputPower, 700, "dernières valeurs conservées")
        XCTAssertNotNil(monitor.lastError)
        XCTAssertNil(monitor.partialMessage)
    }

    func testSuccessiveSamplesCreditEnergy() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1", solar: 3600)
        await monitor.refresh()
        clock.advance(20)
        feed(monitor, "K1", solar: 3600)
        await monitor.refresh()
        XCTAssertEqual(monitor.energyTodayWh, 20, accuracy: 0.001)
    }

    func testErrorResetsSampleClock() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1", solar: 3600)
        await monitor.refresh()
        clock.advance(10)
        monitor.cloudPhase = .failed("boom")
        await monitor.refresh()
        clock.advance(10)
        monitor.cloudPhase = .live
        feed(monitor, "K1", solar: 3600)
        await monitor.refresh()
        XCTAssertEqual(monitor.energyTodayWh, 0, "l'intervalle d'erreur n'est pas crédité")
        XCTAssertEqual(monitor.todayCurves.solarWh, 0, accuracy: 0.001)
    }

    // MARK: - Réveil et changement de jour

    func testWakeWaitsThreeSecondsBeforeRestarting() async {
        let monitor = makeMonitor()
        await monitor.resumeAfterWake()
        XCTAssertEqual(sleeps, [.seconds(3)], "le Wi-Fi a 3 s pour remonter avant le poll")
    }

    /// Mode local : la lecture est datée par l'horloge de Monitor, pas par
    /// l'horloge réelle — le compteur du jour bascule à minuit local.
    func testLocalEnergyRollsOverAtLocalMidnight() async {
        let monitor = makeMonitor { $0.set(["A"], forKey: "deviceHosts") }
        transport.set(url("A"), json: report(solar: 3600))
        let midnight = Calendar.current.startOfDay(
            for: Calendar.current.date(byAdding: .day, value: 1, to: t0)!)
        clock.now = midnight - 20
        await monitor.refresh()
        clock.advance(10)
        await monitor.refresh()
        XCTAssertEqual(monitor.energyTodayWh, 10, accuracy: 0.001)

        clock.advance(15)
        await monitor.refresh()
        XCTAssertEqual(monitor.energyTodayWh, 0, "nouveau jour : compteur remis à zéro")
        XCTAssertEqual(defaults.double(forKey: "energyWh-\(dayKey(0))"), 10, accuracy: 0.001)
        XCTAssertNotNil(defaults.object(forKey: "energyWh-\(dayKey(1))"))
    }

    // MARK: - Watchdogs par appareil

    func testSilentDeviceNotifiedWhenOthersAnswer() async {
        let monitor = makeCloudMonitor(devices: ["K1", "K2"])
        for step in [0.0, 599, 1] {
            clock.advance(step)
            feed(monitor, "K1")
            await monitor.refresh()
            if step != 1 { XCTAssertEqual(notifier.count("unreachable-K2"), 0) }
        }
        XCTAssertEqual(notifier.count("unreachable-K2"), 1)
    }

    func testSilentDeviceNotNotifiedWhenNobodyAnswers() async {
        let monitor = makeCloudMonitor(devices: ["K1", "K2"])
        await monitor.refresh()
        clock.advance(600)
        await monitor.refresh()
        XCTAssertFalse(notifier.ids.contains { $0.hasPrefix("unreachable-") })
        XCTAssertEqual(notifier.count("unreachable"), 1, "la coupure totale reste au watchdog global")
    }

    func testProductionAnomalyWithSunPosition() async {
        let monitor = makeCloudMonitor(devices: ["K1"]) {
            $0.set(45.0, forKey: "sunLatitude")
            $0.set(5.0, forKey: "sunLongitude")
        }
        for step in [0.0, 1799] {
            clock.advance(step)
            feed(monitor, "K1", solar: 0, home: 0)
            await monitor.refresh()
        }
        XCTAssertEqual(notifier.count("production-anomaly-K1"), 0)
        clock.advance(1)
        feed(monitor, "K1", solar: 0, home: 0)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("production-anomaly-K1"), 1)
    }

    func testNoProductionAnomalyWithoutSunPosition() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        for step in [0.0, 1800, 1800] {
            clock.advance(step)
            feed(monitor, "K1", solar: 0, home: 0)
            await monitor.refresh()
        }
        XCTAssertFalse(notifier.ids.contains { $0.hasPrefix("production-anomaly") })
    }

    // MARK: - Watchdog global

    func testGlobalOutageNotifiedAfterUnreachableMinutes() async {
        let monitor = makeMonitor { $0.set(["A"], forKey: "deviceHosts") }
        clock.advance(599)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("unreachable"), 0)
        XCTAssertFalse(monitor.offlineAlert)
        clock.advance(1)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("unreachable"), 1)
        XCTAssertTrue(monitor.offlineAlert)
        clock.advance(60)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("unreachable"), 1, "une seule fois par épisode")
    }

    func testGlobalOutageHonoursCustomDelay() async {
        let monitor = makeMonitor {
            $0.set(["A"], forKey: "deviceHosts")
            $0.set(20.0, forKey: "unreachableMinutes")
        }
        clock.advance(1199)
        await monitor.refresh()
        XCTAssertFalse(monitor.offlineAlert)
        clock.advance(1)
        await monitor.refresh()
        XCTAssertTrue(monitor.offlineAlert)
    }

    func testOfflineAlertWithoutNotificationWhenDisabled() async {
        let monitor = makeMonitor {
            $0.set(["A"], forKey: "deviceHosts")
            $0.set(false, forKey: "notifyUnreachable")
        }
        clock.advance(600)
        await monitor.refresh()
        XCTAssertTrue(monitor.offlineAlert)
        XCTAssertEqual(notifier.count("unreachable"), 0)
    }

    func testSuccessClearsOfflineAlert() async {
        let monitor = makeMonitor { $0.set(["A"], forKey: "deviceHosts") }
        clock.advance(600)
        await monitor.refresh()
        XCTAssertTrue(monitor.offlineAlert)
        transport.set(url("A"), json: report())
        await monitor.refresh()
        XCTAssertFalse(monitor.offlineAlert)
    }

    // MARK: - Alertes batterie

    func testLowSocSingleDeviceUsesPlainIdentifier() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1", soc: 10)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("low-soc"), 1)
    }

    func testLowSocWithSeveralDevicesSuffixesIdentifier() async {
        let monitor = makeCloudMonitor(devices: ["K1", "K2"])
        feed(monitor, "K1", soc: 10)
        feed(monitor, "K2", soc: 90)
        await monitor.refresh()
        XCTAssertEqual(notifier.count("low-soc-K1"), 1)
        XCTAssertEqual(notifier.count("low-soc"), 0)
        XCTAssertEqual(notifier.count("low-soc-K2"), 0)
    }

    func testLowSocHysteresis() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        for soc in [10.0, 20, 10] {
            feed(monitor, "K1", soc: soc)
            await monitor.refresh()
        }
        XCTAssertEqual(notifier.count("low-soc"), 1, "pas de réarmement à seuil + 5")
        for soc in [21.0, 10] {
            feed(monitor, "K1", soc: soc)
            await monitor.refresh()
        }
        XCTAssertEqual(notifier.count("low-soc"), 2, "réarmé au-delà de seuil + 5")
    }

    func testFullBatteryOnlyWhenEnabled() async {
        let off = makeCloudMonitor(devices: ["K1"])
        feed(off, "K1", soc: 100)
        await off.refresh()
        XCTAssertEqual(notifier.count("full-battery"), 0)

        let on = makeCloudMonitor(devices: ["K1"]) { $0.set(true, forKey: "notifyFullBattery") }
        feed(on, "K1", soc: 100)
        await on.refresh()
        XCTAssertEqual(notifier.count("full-battery"), 1)
    }

    // MARK: - Tirage réseau et record du jour

    func testGridDrawAtMostOncePerHour() async {
        let monitor = makeCloudMonitor(devices: ["K1"]) { $0.set(true, forKey: "notifyGridDraw") }
        for (step, expected) in [(0.0, 1), (3600, 1), (1, 2)] {
            clock.advance(step)
            feed(monitor, "K1", solar: 200, grid: 100)
            await monitor.refresh()
            XCTAssertEqual(notifier.count("grid-draw"), expected, "après +\(step) s")
        }
    }

    private func seedHistory(_ defaults: UserDefaults, previousDays: Int, todayWh: Double) {
        for offset in 1...previousDays {
            defaults.set(Double(offset) * 1000, forKey: "energyWh-\(dayKey(-offset))")
        }
        defaults.set(todayWh, forKey: "energyWh-\(dayKey(0))")
    }

    func testDailyRecordWithFourDaysOfHistory() async {
        let monitor = makeCloudMonitor(devices: ["K1"]) {
            $0.set(true, forKey: "notifyDailyRecord")
            self.seedHistory($0, previousDays: 3, todayWh: 5000)
        }
        feed(monitor, "K1", solar: 0)
        await monitor.refresh()
        XCTAssertEqual(monitor.dailyEnergy.count, 4)
        XCTAssertEqual(notifier.count("daily-record"), 1)
    }

    func testNoDailyRecordWithThreeDaysOfHistory() async {
        let monitor = makeCloudMonitor(devices: ["K1"]) {
            $0.set(true, forKey: "notifyDailyRecord")
            self.seedHistory($0, previousDays: 2, todayWh: 5000)
        }
        feed(monitor, "K1", solar: 0)
        await monitor.refresh()
        XCTAssertEqual(monitor.dailyEnergy.count, 3)
        XCTAssertEqual(notifier.count("daily-record"), 0)
    }

    func testDailyRecordOncePerDay() async {
        let monitor = makeCloudMonitor(devices: ["K1"]) {
            $0.set(true, forKey: "notifyDailyRecord")
            self.seedHistory($0, previousDays: 3, todayWh: 5000)
        }
        for _ in 0..<3 {
            clock.advance(10)
            feed(monitor, "K1", solar: 3600)
            await monitor.refresh()
        }
        XCTAssertEqual(notifier.count("daily-record"), 1)
    }

    // MARK: - Collecteur 24/7

    private func makeCollectorMonitor(_ seed: @escaping (UserDefaults) -> Void) -> Monitor {
        makeMonitor {
            $0.set("srv", forKey: "historyServer")
            seed($0)
        }
    }

    private func serveCollector(days: [(String, Double)], todayWh: Double) {
        let list = days.map { #"{"day":"\#($0.0)","wh":\#($0.1)}"# }.joined(separator: ",")
        transport.set("http://srv/daily?days=90", json: "[\(list)]")
        transport.set("http://srv/today", json: #"{"day":"\#(dayKey(0))","wh":\#(todayWh)}"#)
    }

    /// Sans jeton, aucune en-tête ; avec, chaque requête au collecteur porte
    /// `Bearer`, et l'effacer revient à des requêtes nues.
    func testCollectorTokenIsSentAsBearer() async throws {
        let monitor = makeCollectorMonitor { _ in }
        serveCollector(days: [], todayWh: 0)
        await monitor.loadServerCurves(day: dayKey(0), force: true)
        XCTAssertFalse(transport.requests.isEmpty)
        XCTAssertTrue(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })

        monitor.saveCollectorToken("  s3cret ")
        XCTAssertTrue(monitor.hasCollectorToken)
        XCTAssertEqual(credentials.items[KeychainHelper.collectorTokenAccount], "s3cret")
        let before = transport.requests.count
        await monitor.loadServerCurves(day: dayKey(0), force: true)
        let sent = transport.requests.dropFirst(before)
        XCTAssertFalse(sent.isEmpty)
        XCTAssertTrue(sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer s3cret" })

        monitor.saveCollectorToken("")
        XCTAssertFalse(monitor.hasCollectorToken)
        XCTAssertNil(credentials.items[KeychainHelper.collectorTokenAccount])
    }

    // MARK: - Réglages d'installation pour l'iPhone

    private func installation(gain: Double = 1.2, peak: Double = 1800) -> InstallationSettings {
        InstallationSettings(latitude: 0.5, longitude: 0.5,
                             arrays: [PanelArray(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!, peakWatts: peak)],
                             correction: SolarCorrection(gain: gain),
                             updatedAt: clock.now)
    }

    private func settingsPuts() -> [URLRequest] {
        transport.requests.filter { $0.url?.absoluteString == "http://srv/settings" }
    }

    /// Envoi en PUT avec le JSON ; le même contenu n'est pas renvoyé.
    func testInstallationSettingsArePutOnceUntilTheyChange() async throws {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"ok":true}"#)
        let sent = await monitor.pushInstallationSettings(installation())
        XCTAssertTrue(sent)
        let put = try XCTUnwrap(settingsPuts().first)
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(InstallationSettings.decode(try XCTUnwrap(put.httpBody)), installation())

        clock.advance(60)
        let again = await monitor.pushInstallationSettings(installation())
        XCTAssertFalse(again)
        XCTAssertEqual(settingsPuts().count, 1)

        let changed = await monitor.pushInstallationSettings(installation(peak: 2400))
        XCTAssertTrue(changed)
        XCTAssertEqual(settingsPuts().count, 2)
    }

    /// Un calage seul attend 15 min entre deux envois.
    func testGainOnlyChangeIsThrottled() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"ok":true}"#)
        await monitor.pushInstallationSettings(installation(gain: 1.2))
        clock.advance(60)
        await monitor.pushInstallationSettings(installation(gain: 1.25))
        XCTAssertEqual(settingsPuts().count, 1)
        clock.advance(Monitor.gainOnlyPushInterval)
        await monitor.pushInstallationSettings(installation(gain: 1.25))
        XCTAssertEqual(settingsPuts().count, 2)
    }

    /// Un collecteur ancien (404) n'est pas relancé à chaque calcul ; un
    /// autre contenu, ou le délai écoulé, relance l'envoi.
    func testOldCollectorIsNotHammered() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"error":"not found"}"#, status: 404)
        let sent = await monitor.pushInstallationSettings(installation())
        XCTAssertFalse(sent)
        clock.advance(Monitor.settingsRetryDelay)
        await monitor.pushInstallationSettings(installation())
        XCTAssertEqual(settingsPuts().count, 1)
        clock.advance(Monitor.settingsUnsupportedDelay)
        await monitor.pushInstallationSettings(installation())
        XCTAssertEqual(settingsPuts().count, 2)
        await monitor.pushInstallationSettings(installation(peak: 2400))
        XCTAssertEqual(settingsPuts().count, 3)
    }

    /// Un calage qui bouge ne relance pas un envoi en échec avant le délai.
    func testDriftingGainDoesNotBypassRetryDelay() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"error":"not found"}"#, status: 404)
        await monitor.pushInstallationSettings(installation(gain: 1.2))
        for step in 1...5 {
            clock.advance(60)
            await monitor.pushInstallationSettings(installation(gain: 1.2 + Double(step) / 1000))
        }
        XCTAssertEqual(settingsPuts().count, 1)
        transport.fail("http://srv/settings")
        await monitor.pushInstallationSettings(installation(peak: 2400))
        XCTAssertEqual(settingsPuts().count, 2)
        clock.advance(60)
        await monitor.pushInstallationSettings(installation(gain: 1.3, peak: 2400))
        XCTAssertEqual(settingsPuts().count, 2)
    }

    /// Sans jeton non plus, l'envoi ne suit pas de redirection.
    func testSettingsPutNeverFollowsRedirects() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"ok":true}"#)
        await monitor.pushInstallationSettings(installation())
        XCTAssertEqual(transport.withoutRedirects, 1)
    }

    /// Avec un jeton, l'envoi porte `Bearer` ; sans collecteur, rien ne part.
    func testInstallationSettingsCarryTokenAndNeedACollector() async {
        let monitor = makeCollectorMonitor { _ in }
        monitor.saveCollectorToken("s3cret")
        transport.set("http://srv/settings", json: #"{"ok":true}"#)
        await monitor.pushInstallationSettings(installation())
        XCTAssertEqual(settingsPuts().last?.value(forHTTPHeaderField: "Authorization"), "Bearer s3cret")

        let local = makeMonitor { _ in }
        let sent = await local.pushInstallationSettings(installation())
        XCTAssertFalse(sent)
        XCTAssertTrue(settingsPuts().isEmpty)
    }

    /// Changer de collecteur oublie ce qui a été envoyé à l'ancien.
    func testNewCollectorReceivesTheSettingsAgain() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/settings", json: #"{"ok":true}"#)
        transport.set("http://other/settings", json: #"{"ok":true}"#)
        await monitor.pushInstallationSettings(installation())
        monitor.historyServer = "other"
        let sent = await monitor.pushInstallationSettings(installation())
        XCTAssertTrue(sent)
        XCTAssertEqual(transport.count("http://other/settings"), 1)
    }

    /// Un 401 du collecteur se distingue d'un collecteur injoignable.
    func testCollectorRejectingTokenIsReported() async {
        let monitor = makeCollectorMonitor { _ in }
        transport.set("http://srv/curves?day=\(dayKey(0))", json: #"{"error":"unauthorized"}"#, status: 401)
        transport.set("http://srv/days", json: #"{"error":"unauthorized"}"#, status: 401)
        await monitor.loadServerCurves(day: dayKey(0), force: true)
        XCTAssertTrue(monitor.collectorUnauthorized)
        transport.set("http://srv/days", json: "[]")
        await monitor.loadServerCurves(day: dayKey(0), force: true)
        XCTAssertFalse(monitor.collectorUnauthorized)
    }

    /// « Maintenant » montre aussi les heures où l'app ne tournait pas.
    func testTodayCurvesIncludeCollectorSlots() async throws {
        let monitor = makeCollectorMonitor { _ in }
        serveCollector(days: [], todayWh: 0)
        var remote = DayCurves(day: dayKey(0))
        remote.ingest(.init(solar: 500, home: 400, battery: 0, gridToHome: 100),
                      at: t0.addingTimeInterval(-3600), minuteOfDay: 60, maxDt: 60)
        transport.set("http://srv/curves?day=\(dayKey(0))",
                      json: String(decoding: try JSONEncoder().encode(remote), as: UTF8.self))
        await monitor.refreshHistoryFromServer()
        XCTAssertTrue(monitor.todayCurves.solar.isEmpty, "rien mesuré par ce Mac")
        XCTAssertEqual(monitor.mergedTodayCurves.solar.means[12], 500)
        let totals = await monitor.loadDayTotals(for: [dayKey(0)])
        XCTAssertEqual(try XCTUnwrap(totals[dayKey(0)]?.selfSufficiency), 0.75, accuracy: 0.001)
        // Les mesures de l'ancien collecteur disparaissent avec son adresse.
        monitor.historyServer = ""
        XCTAssertTrue(monitor.mergedTodayCurves.solar.isEmpty)
    }

    /// Reçu en cours de journée, un jour est redemandé une fois terminé, puis plus.
    func testCollectorDayFetchedBeforeItsEndIsFetchedAgain() async throws {
        let monitor = makeCollectorMonitor { _ in }
        let day = dayKey(0)
        func serve(slots: Int) throws {
            let row = DayTotals(day: day, solarWh: 0, homeWh: Double(slots), chargedWh: 0, dischargedWh: 0,
                                gridToHomeWh: 0, homeSlots: slots, gridSamples: 0)
            transport.set("http://srv/totals?from=\(day)&to=\(day)",
                          json: String(decoding: try JSONEncoder().encode([row]), as: UTF8.self))
            transport.set("http://srv/curves?day=\(day)",
                          json: String(decoding: try JSONEncoder().encode(DayCurves(day: day)), as: UTF8.self))
        }
        try serve(slots: 120)
        await monitor.loadServerTotals(for: [day])
        await monitor.loadServerCurves(day: day)
        XCTAssertEqual(monitor.serverTotals[day]?.homeSlots, 120)

        clock.now.addTimeInterval(86_400)
        try serve(slots: 288)
        for _ in 0..<2 {
            await monitor.loadServerTotals(for: [day])
            await monitor.loadServerCurves(day: day)
        }
        XCTAssertEqual(monitor.serverTotals[day]?.homeSlots, 288)
        XCTAssertEqual(transport.count("http://srv/totals?from=\(day)&to=\(day)"), 2)
        XCTAssertEqual(transport.count("http://srv/curves?day=\(day)"), 2)
    }

    /// Vue Jour d'un jour mesuré en partie : durée sous la date, note du Smart CT.
    func testRenderPartialDayView() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RENDER_ONBOARDING"] == "1", "RENDER_ONBOARDING=1 pour produire les PNG")
        let dir = try XCTUnwrap(env["RENDER_DIR"], "RENDER_DIR manquant")
        let monitor = makeCollectorMonitor { _ in }
        let day = dayKey(-1)
        var curves = DayCurves(day: day)
        for minute in stride(from: 6 * 60, to: 24 * 60, by: 5) {
            let solar = max(0, sin((Double(minute) / 60 - 6) / 14 * .pi)) * 1800
            let meter: Double? = (12 * 60..<16 * 60).contains(minute) ? nil : max(0, 420 - solar)
            curves.ingest(.init(solar: solar, home: 420, battery: 0, gridToHome: meter),
                          at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
        }
        monitor.serverCurves[day] = curves
        HistoryNavigation.shared.pendingDay = day

        let root = DayCurvesView()
            .environmentObject(monitor)
            .environmentObject(ProjectionService(monitor: monitor, defaults: defaults))
            .padding()
            .frame(width: 700, height: 1700, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 1700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.layoutIfNeeded()
        // Les courbes sont chargées par une tâche de la vue.
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(50)) }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "\(dir)/partial-day-view.png"))
    }

    func testCollectorMergeKeepsPerDayMax() async {
        let monitor = makeCollectorMonitor {
            $0.set(500.0, forKey: "energyWh-\(self.dayKey(-4))")
            $0.set(900.0, forKey: "energyWh-\(self.dayKey(-3))")
            $0.set(300.0, forKey: "energyWh-\(self.dayKey(-2))")
        }
        serveCollector(days: [(dayKey(-4), 800), (dayKey(-3), 100), (dayKey(-1), 400)], todayWh: 0)
        await monitor.refreshHistoryFromServer()
        let byDay = Dictionary(uniqueKeysWithValues: monitor.dailyEnergy.map { ($0.day, $0.wh) })
        XCTAssertEqual(byDay[dayKey(-4)], 800, "collecteur plus grand")
        XCTAssertEqual(byDay[dayKey(-3)], 900, "local plus grand")
        XCTAssertEqual(byDay[dayKey(-2)], 300, "local seul")
        XCTAssertEqual(byDay[dayKey(-1)], 400, "collecteur seul")
        XCTAssertEqual(monitor.dailyEnergy.map(\.day), monitor.dailyEnergy.map(\.day).sorted())
        XCTAssertTrue(monitor.historyFromServer)
    }

    func testCollectorMergeKeepsLast14Days() async {
        let monitor = makeCollectorMonitor { _ in }
        serveCollector(days: (1...20).map { (dayKey(-$0), 100.0) }, todayWh: 0)
        await monitor.refreshHistoryFromServer()
        XCTAssertEqual(monitor.dailyEnergy.count, 14)
        XCTAssertEqual(monitor.dailyEnergy.first?.day, dayKey(-14))
        XCTAssertEqual(monitor.dailyEnergy.last?.day, dayKey(-1))
    }

    func testCollectorTodayRaisesLocalEnergy() async {
        let monitor = makeCollectorMonitor { $0.set(5000.0, forKey: "energyWh-\(self.dayKey(0))") }
        serveCollector(days: [], todayWh: 9000)
        await monitor.refreshHistoryFromServer()
        XCTAssertEqual(monitor.energyTodayWh, 9000)
    }

    func testCollectorTodayNeverLowersLocalEnergy() async {
        let monitor = makeCollectorMonitor { $0.set(5000.0, forKey: "energyWh-\(self.dayKey(0))") }
        serveCollector(days: [], todayWh: 1000)
        await monitor.refreshHistoryFromServer()
        XCTAssertEqual(monitor.energyTodayWh, 5000)
    }

    func testCollectorFetchedAtMostOncePerMinute() async {
        let monitor = makeCollectorMonitor { _ in }
        serveCollector(days: [], todayWh: 0)
        await monitor.refreshHistoryFromServer()
        clock.advance(59)
        await monitor.refreshHistoryFromServer()
        XCTAssertEqual(transport.count("http://srv/today"), 1)
        clock.advance(1)
        await monitor.refreshHistoryFromServer()
        XCTAssertEqual(transport.count("http://srv/today"), 2)
    }

    // MARK: - Widget

    func testWidgetReloadAtMostEvery120Seconds() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        for (step, expected) in [(0.0, 1), (119, 1), (1, 2)] {
            clock.advance(step)
            feed(monitor, "K1")
            await monitor.refresh()
            XCTAssertEqual(widgets.reloads, expected, "après +\(step) s")
        }
        XCTAssertEqual(widgets.snapshots, 3, "l'instantané est écrit à chaque poll réussi")
    }

    // MARK: - Rétention

    func testEnergyOlderThan90DaysIsPruned() {
        _ = makeMonitor {
            $0.set(1.0, forKey: "energyWh-\(self.dayKey(-91))")
            $0.set(2.0, forKey: "energyWh-\(self.dayKey(-89))")
        }
        XCTAssertNil(defaults.object(forKey: "energyWh-\(dayKey(-91))"))
        XCTAssertEqual(defaults.double(forKey: "energyWh-\(dayKey(-89))"), 2)
    }

    func testAuxKeysOutsideLast15DaysArePruned() {
        let prefixes = ["solarCurve-", "peakW-", "storedWh-", "gridWh-", "homeCurve-", "homePeakW-", "dayCurves-"]
        _ = makeMonitor { defaults in
            for offset in 1...20 {
                defaults.set(100.0, forKey: "energyWh-\(self.dayKey(-offset))")
            }
            for prefix in prefixes {
                defaults.set(1.0, forKey: prefix + self.dayKey(-16))
                defaults.set(1.0, forKey: prefix + self.dayKey(-15))
            }
        }
        for prefix in prefixes {
            XCTAssertNil(defaults.object(forKey: prefix + dayKey(-16)), prefix)
            XCTAssertNotNil(defaults.object(forKey: prefix + dayKey(-15)), prefix)
        }
        XCTAssertEqual(defaults.double(forKey: "energyWh-\(dayKey(-16))"), 100, "Wh gardés 90 jours")
    }

    // MARK: - Écriture (pilotage)

    func testWriteIsRefusedInCloudMode() async {
        let monitor = makeCloudMonitor(devices: ["K1"])
        feed(monitor, "K1")
        await monitor.refresh()
        do {
            try await monitor.writeProperties(["outputLimit": 100], to: "K1")
            XCTFail("écriture acceptée en mode Cloud")
        } catch ZendureError.cloudReadOnly {
        } catch {
            XCTFail("erreur inattendue \(error)")
        }
        XCTAssertFalse(transport.requests.contains { $0.httpMethod == "POST" })
    }

    // MARK: - Notifications refusées

    private let alertKeys = ["lowSocAlertEnabled", "notifyFullBattery", "notifyGridDraw",
                             "notifyDailyRecord", "notifyUnreachable", "notifyNoProduction"]

    func testNotificationsDeniedFlaggedForAnySingleEnabledAlert() {
        for enabled in alertKeys {
            let monitor = makeMonitor { defaults in
                for key in self.alertKeys { defaults.set(key == enabled, forKey: key) }
            }
            notifier.denied = true
            monitor.refreshNotificationsStatus()
            XCTAssertTrue(monitor.notificationsDenied, enabled)
        }
    }

    func testNotificationsDeniedClearedWhenNoAlertEnabled() {
        let monitor = makeMonitor { defaults in
            for key in self.alertKeys { defaults.set(false, forKey: key) }
        }
        notifier.denied = true
        monitor.refreshNotificationsStatus()
        XCTAssertFalse(monitor.notificationsDenied)
    }
}
