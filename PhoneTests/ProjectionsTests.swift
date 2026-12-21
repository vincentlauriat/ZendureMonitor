import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Réponses HTTP figées pour `CollectorClient` (statut et corps par chemin).
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [String: (Int, String)] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let (status, body) = Self.responses[path] ?? (404, #"{"error":"not found"}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func client() -> CollectorClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        var client = CollectorClient(server: "collector.test:8897", token: nil)
        client.session = URLSession(configuration: config)
        return client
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
        // Deux appareils : niveau pondéré du collecteur, tous les packs, aucun réglage.
        let several = try XCTUnwrap(BatteryReading(collector: DemoData.now))
        XCTAssertEqual(several, BatteryReading(electricLevel: 68, batteryCapacityWh: 9600))
    }

    func testSettingsNotPushedYetIsNil() async throws {
        StubProtocol.responses = ["/settings": (404, #"{"error":"no settings"}"#)]
        let settings = try await StubProtocol.client().settings()
        XCTAssertNil(settings)
    }

    func testSettingsDecodeAndUnreadableFails() async throws {
        let data = try DemoData.settings().encoded()
        StubProtocol.responses = ["/settings": (200, String(decoding: data, as: UTF8.self))]
        let settings = try await StubProtocol.client().settings()
        XCTAssertEqual(settings?.arrays.count, 2)

        StubProtocol.responses = ["/settings": (200, #"{"version":99}"#)]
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
        let source = NowModel(defaults: UserDefaults(suiteName: name)!)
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
        let source = NowModel(defaults: UserDefaults(suiteName: "projections-\(UUID().uuidString)")!)
        let model = ProjectionsModel()
        await model.update(source: source)
        XCTAssertEqual(model.status, .notConfigured)
        XCTAssertNil(model.pair)
    }

    func testChangingCollectorDropsTheResult() async {
        let (source, model) = await Self.demoModels()
        XCTAssertNotNil(model.pair)
        source.server = "collector.invalid:1"
        model.batteryChanged(source: source)
        XCTAssertNotNil(model.pair, "un autre collecteur ne recalcule rien avant son propre chargement")
        let task = Task { await model.update(source: source) }
        task.cancel()
        await task.value
        XCTAssertNil(model.pair)
        XCTAssertNil(model.settings)
    }

    func testVerdictWording() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ProjectionsContent.clock(start, from: start).count, 5)  // « HH:mm »
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        XCTAssertTrue(ProjectionsContent.clock(tomorrow, from: start).hasSuffix("demain"))
    }
}
