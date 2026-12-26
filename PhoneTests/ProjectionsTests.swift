import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Réponses HTTP figées pour `CollectorClient` : statut et corps par requête.
/// L'état partagé est protégé par un verrou (tests éventuellement parallèles).
final class StubProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: @Sendable (URL) -> (Int, String) = { _ in (404, "{}") }

    /// Remplace les réponses : `handler` reçoit l'URL demandée.
    static func respond(_ handler: @escaping @Sendable (URL) -> (Int, String)) {
        lock.withLock { Self.handler = handler }
    }

    static func respond(_ responses: [String: (Int, String)]) {
        respond { url in responses[url.path] ?? (404, #"{"error":"not found"}"#) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let (status, body) = Self.lock.withLock { Self.handler }(url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    static func client() -> CollectorClient {
        CollectorClient(server: "collector.test:8897", token: nil, session: session())
    }
}

final class CollectorProjectionPayloadTests: XCTestCase {
    private let older = #"{"ts":1000,"age":3,"solar":800,"home":450,"battery":-200,"soc":64,"gridToHome":0,"ct":-150,"outputHome":600,"gridIn":0,"packs":2,"devices":[{"solar":800,"outputHome":600,"gridIn":0,"packIn":0,"packOut":200,"soc":64,"packs":2}],"lastError":null}"#

    func testOlderNowPayloadDecodesWithoutBatterySettings() throws {
        let device = try JSONDecoder().decode(CollectorNow.self, from: Data(older.utf8)).devices[0]
        XCTAssertNil(device.socMin)
        XCTAssertNil(device.socMax)
        XCTAssertNil(device.outputLimit)
        XCTAssertEqual(device.packTypes, [])
    }

    func testNewNowPayloadDecodesBatterySettings() throws {
        let newer = older.replacingOccurrences(
            of: #""packs":2}"#,
            with: #""packs":2,"socMin":10,"socMax":95,"outputLimit":800,"packTypes":[350,null]}"#)
        let now = try JSONDecoder().decode(CollectorNow.self, from: Data(newer.utf8))
        let device = now.devices[0]
        XCTAssertEqual(device.socMin, 10)
        XCTAssertEqual(device.socMax, 95)
        XCTAssertEqual(device.outputLimit, 800)
        XCTAssertEqual(device.packTypes, [350, nil])
        // Un pack de type inconnu : capacité inconnue, réglages gardés.
        XCTAssertEqual(BatteryReading(collector: now),
                       BatteryReading(electricLevel: 64, socMin: 10, socMax: 95, outputLimit: 800))
    }

    func testBatteryReadingSingleAndSeveralDevices() throws {
        let single = try XCTUnwrap(BatteryReading(collector: CollectorNow(
            ts: 0, age: 0, solar: 0, home: 0, battery: 0, soc: 70, gridToHome: nil, ct: nil, outputHome: 0,
            gridIn: 0, packs: 2, devices: [DemoData.now.devices[0]], lastError: nil)))
        XCTAssertEqual(single, BatteryReading(electricLevel: 70, socMin: 10, socMax: 100, outputLimit: 800,
                                              batteryCapacityWh: 4800))
        // Deux appareils : niveau pondéré du collecteur, tous les packs, réserve et plafond communs.
        let several = try XCTUnwrap(BatteryReading(collector: DemoData.now))
        XCTAssertEqual(several, BatteryReading(electricLevel: 68, socMin: 10, socMax: 100, batteryCapacityWh: 9600))
    }

    func testSettingsNotPushedYetIsNil() async throws {
        StubProtocol.respond(["/settings": (404, #"{"error":"no settings"}"#)])
        let settings = try await StubProtocol.client().settings()
        XCTAssertNil(settings)
    }

    func testSettingsDecodeAndUnreadableFails() async throws {
        let data = try DemoData.settings().encoded()
        StubProtocol.respond(["/settings": (200, String(decoding: data, as: UTF8.self))])
        let settings = try await StubProtocol.client().settings()
        XCTAssertEqual(settings?.arrays.count, 2)

        StubProtocol.respond(["/settings": (200, #"{"version":99}"#)])
        do {
            _ = try await StubProtocol.client().settings()
            XCTFail("une installation illisible doit échouer")
        } catch {
            XCTAssertEqual(error as? CollectorClient.Failure, .badSettings)
        }
    }

    func testHealthTellsOlderCollectorApart() throws {
        let older = #"{"ok":true,"devices":["a"],"ct":null,"lastSample":1,"lastError":null}"#
        let newer = #"{"ok":true,"devices":["a"],"ct":null,"lastSample":1,"lastError":null,"features":["now","settings"]}"#
        XCTAssertFalse(try JSONDecoder().decode(CollectorHealth.self, from: Data(older.utf8)).supportsSettings)
        XCTAssertTrue(try JSONDecoder().decode(CollectorHealth.self, from: Data(newer.utf8)).supportsSettings)
    }
}

@MainActor
final class ProjectionsModelTests: XCTestCase {
    static func demoModels() async -> (NowModel, ProjectionsModel) {
        let name = "projections-\(UUID().uuidString)"
        let source = NowModel(defaults: UserDefaults(suiteName: name)!, tokens: MemoryTokens().store)
        source.server = NowModel.demoServer
        await source.refresh()
        let model = ProjectionsModel()
        await model.update(source: source)
        return (source, model)
    }

    func testDemoProducesAPairForEveryHorizonAndSky() async throws {
        let (_, model) = await Self.demoModels()
        XCTAssertEqual(model.status, .ready)
        XCTAssertNotNil(model.settings)
        for hours in ProjectionCalculator.horizons {
            for sky in ProjectionsModel.skies {
                model.horizonHours = hours
                model.sky = sky
                let pair = try XCTUnwrap(model.pair, "\(hours) h, \(sky)")
                XCTAssertGreaterThan(pair.scenario.storage.levels.count, 2)
                XCTAssertFalse(pair.scenario.storage.truncated, "\(hours) h, \(sky)")
            }
        }
    }

    func testWithoutCollectorNothingIsComputed() async {
        let source = NowModel(defaults: UserDefaults(suiteName: "projections-\(UUID().uuidString)")!,
                                tokens: MemoryTokens().store)
        let model = ProjectionsModel()
        await model.update(source: source)
        XCTAssertEqual(model.status, .notConfigured)
        XCTAssertNil(model.pair)
    }

    func testChangingCollectorDropsTheResultAtOnce() async {
        let (source, model) = await Self.demoModels()
        XCTAssertNotNil(model.pair)
        source.server = "collector.invalid:1"
        // Ce que fait RootView au changement d'adresse, onglet affiché ou non.
        model.sourceChanged(source)
        XCTAssertNil(model.pair)
        XCTAssertNil(model.settings)
        model.batteryChanged(source: source)
        XCTAssertNil(model.pair, "rien n'est recalculé avant le chargement du nouveau collecteur")
    }

    // MARK: - Collecteur simulé

    private struct WeatherDown: Error {}

    /// Collecteur simulé : `/now` (âge en s), `/settings` et 7 jours de
    /// courbes de démonstration ; `override` remplace des réponses par chemin
    /// (ou par jour pour `/curves`).
    private func collector(age: Int = 2, override: [String: (Int, String)] = [:]) async throws
        -> (NowModel, ProjectionsModel) {
        var now = DemoData.now
        now.ts = Int(Date().timeIntervalSince1970) - age
        now.age = age
        let encoder = JSONEncoder()
        let nowJSON = String(decoding: try encoder.encode(now), as: UTF8.self)
        let settingsJSON = String(decoding: try DemoData.settings().encoded(), as: UTF8.self)
        var days: [String: String] = [:]
        for day in DemoData.recentDays() { days[day.day] = String(decoding: try encoder.encode(day), as: UTF8.self) }
        let fixedDays = days
        StubProtocol.respond { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let day = query?.first { $0.name == "day" }?.value ?? ""
            if let response = override[url.path] ?? override[day] { return response }
            switch url.path {
            case "/now": return (200, nowJSON)
            case "/settings": return (200, settingsJSON)
            case "/curves": return fixedDays[day].map { (200, $0) } ?? (404, "{}")
            default: return (404, "{}")
            }
        }
        let source = NowModel(defaults: UserDefaults(suiteName: "projections-\(UUID().uuidString)")!,
                                tokens: MemoryTokens().store)
        source.session = StubProtocol.session()
        source.server = "collector.test:8897"
        await source.refresh()
        let model = ProjectionsModel()
        model.fetchWeather = { _, _ in DemoData.weather() }
        return (source, model)
    }

    func testMacNotPushedYetVersusOlderCollector() async throws {
        let (source, model) = try await collector(override: [
            "/settings": (404, #"{"error":"no settings"}"#),
            "/health": (200, #"{"ok":true,"devices":[],"features":["now","settings"]}"#),
        ])
        await model.update(source: source)
        XCTAssertEqual(model.status, .noSettings)

        let (olderSource, olderModel) = try await collector(override: [
            "/settings": (404, #"{"error":"not found"}"#),
            "/health": (200, #"{"ok":true,"devices":[]}"#),
        ])
        await olderModel.update(source: olderSource)
        XCTAssertEqual(olderModel.status, .collectorTooOld)
    }

    func testRefusedTokenFails() async throws {
        let (source, model) = try await collector(override: ["/settings": (401, "{}")])
        await model.update(source: source)
        XCTAssertEqual(model.status, .failed(CollectorClient.Failure.unauthorized.localizedDescription))
        XCTAssertNil(model.pair)
    }

    func testWeatherFailureFallsBackToClearSky() async throws {
        let (source, model) = try await collector()
        model.fetchWeather = { _, _ in throw WeatherDown() }
        await model.update(source: source)
        XCTAssertEqual(model.status, .ready)
        XCTAssertNotNil(model.weatherError)
        XCTAssertTrue(model.forecastMissing)
        XCTAssertEqual(model.effectiveSky, .clear)
        XCTAssertNotNil(model.pair)
    }

    func testOneFailingDayIsSkipped() async throws {
        let yesterday = DayKey.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        let (source, model) = try await collector(override: [yesterday: (500, "{}")])
        await model.update(source: source)
        XCTAssertEqual(model.status, .ready)
        XCTAssertNotNil(model.pair)
        XCTAssertEqual(model.sky, .forecast)
        XCTAssertFalse(model.forecastMissing)
    }

    func testStaleBatteryPausesTheProjection() async throws {
        let (source, model) = try await collector(age: 600)
        XCTAssertEqual(source.status, .stale(seconds: 600))
        await model.update(source: source)
        guard case .paused(let last) = model.status else { return XCTFail("\(model.status)") }
        XCTAssertNotNil(last)
        XCTAssertNil(model.pair)
    }

    func testVerdictWording() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ProjectionsContent.clock(start, from: start).count, 5)  // « HH:mm »
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        XCTAssertTrue(ProjectionsContent.clock(tomorrow, from: start).hasSuffix("demain"))
    }
}
