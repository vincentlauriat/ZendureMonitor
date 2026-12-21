import SwiftUI
import WidgetKit
import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Widget iPhone : construction de l'entrée, stockage partagé, rendus hors écran.
/// Adresses et mesures fictives (dépôt public).
@MainActor
final class PhoneWidgetTests: XCTestCase {
    private let server = "collector.example:8897"
    /// 2026-12-20 12:00 UTC.
    private let ts = 1_797_768_000

    private func defaults() -> UserDefaults {
        let name = "widget-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func sample(age: Int = 3, soc: Double? = 68, ct: Double? = 150,
                        gridToHome: Double? = 150) -> CollectorNow {
        CollectorNow(ts: ts, age: age, solar: 1840, home: 520, battery: -1100, soc: soc,
                     gridToHome: gridToHome, ct: ct, outputHome: 370, gridIn: 0, packs: 4,
                     devices: [], lastError: nil)
    }

    private var date: Date { Date(timeIntervalSince1970: TimeInterval(ts + 60)) }

    private struct Offline: Error {}

    // MARK: - Entrée

    func testFreshSampleBuildsEntry() async {
        let store = defaults()
        let entry = await PhoneWidgetLoader.entry(date: date, address: " \(server) ", defaults: store) { sample() }
        guard case .sample(let shown) = entry.content else { return XCTFail("\(entry.content)") }
        XCTAssertEqual(shown.soc, 68)
        XCTAssertEqual(shown.solar, 1840)
        XCTAssertEqual(shown.home, 520)
        XCTAssertEqual(shown.grid, .fromGrid(150))
        XCTAssertEqual(shown.measuredAt, Date(timeIntervalSince1970: TimeInterval(ts)))
        XCTAssertFalse(shown.stale)
        // Gardée pour un prochain échec, rattachée à l'adresse sans espaces.
        XCTAssertEqual(SharedStore.lastSample(for: server, in: store), sample())
    }

    func testOldSampleIsStale() async {
        let entry = await PhoneWidgetLoader.entry(date: date, address: server, defaults: defaults()) {
            sample(age: PhoneWidgetLoader.staleAge + 1)
        }
        guard case .sample(let shown) = entry.content else { return XCTFail("\(entry.content)") }
        XCTAssertTrue(shown.stale)
    }

    func testMissingSocAndExport() async {
        // Sortie 900 W, la maison n'en prend que 400 (Smart CT à -500 W) : 500 W exportés.
        var now = sample(soc: nil)
        now.outputHome = 900
        now.ct = -500
        now.gridToHome = 0
        let shown = PhoneWidgetSample(now, stale: false)
        XCTAssertNil(shown.soc)
        XCTAssertEqual(shown.grid, .toGrid(500))
        XCTAssertEqual(PhoneWidgetFormat.percent(shown.soc), "–")
        XCTAssertEqual(PhoneWidgetSample(sample(ct: nil, gridToHome: nil), stale: false).grid, .unmeasured)
    }

    func testFailureFallsBackToLastSampleMarkedStale() async {
        let store = defaults()
        SharedStore.saveLastSample(sample(), server: server, in: store)
        let entry = await PhoneWidgetLoader.entry(date: date.addingTimeInterval(3600), address: server,
                                                  defaults: store) { throw Offline() }
        guard case .sample(let shown) = entry.content else { return XCTFail("\(entry.content)") }
        XCTAssertTrue(shown.stale)
        XCTAssertEqual(shown.measuredAt, Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    func testFailureWithoutLastSampleOrFromAnotherCollector() async {
        let store = defaults()
        SharedStore.saveLastSample(sample(), server: "other.example:8897", in: store)
        let entry = await PhoneWidgetLoader.entry(date: date, address: server, defaults: store) {
            throw CollectorClient.Failure.unauthorized
        }
        XCTAssertEqual(entry.content, .unavailable("Jeton refusé par le collecteur"))
    }

    func testNoAddressAndDemoDoNotFetch() async {
        let empty = await PhoneWidgetLoader.entry(date: date, address: "  ", defaults: defaults()) {
            XCTFail("fetch sans adresse"); return sample()
        }
        XCTAssertEqual(empty.content, .notConfigured)
        let demo = await PhoneWidgetLoader.entry(date: date, address: "demo", defaults: defaults()) {
            XCTFail("fetch en démonstration"); return sample()
        }
        guard case .sample(let shown) = demo.content else { return XCTFail("\(demo.content)") }
        XCTAssertFalse(shown.stale)
        XCTAssertEqual(shown.measuredAt, date)
        XCTAssertEqual(shown.soc, DemoData.now.soc)
    }

    func testMeasureTimeFormat() {
        let utc = TimeZone(identifier: "UTC")!
        let measured = Date(timeIntervalSince1970: TimeInterval(ts + 5 * 60))
        XCTAssertEqual(PhoneWidgetFormat.measureTime(measured, now: date, timeZone: utc), "à 12:05")
        let yesterday = measured.addingTimeInterval(-86_400)
        XCTAssertEqual(PhoneWidgetFormat.measureTime(yesterday, now: date, timeZone: utc), "le 19 déc. à 12:05")
    }

    // MARK: - Stockage partagé

    func testLastSampleRoundTrip() {
        let store = defaults()
        XCTAssertNil(SharedStore.lastSample(for: server, in: store))
        SharedStore.saveLastSample(sample(soc: nil), server: server, in: store)
        XCTAssertEqual(SharedStore.lastSample(for: server, in: store), sample(soc: nil))
        XCTAssertNil(SharedStore.lastSample(for: "other.example:8897", in: store))
        SharedStore.clearLastSample(in: store)
        XCTAssertNil(SharedStore.lastSample(for: server, in: store))
    }

    func testChangingAddressClearsLastSample() {
        let store = defaults()
        let model = NowModel(defaults: store)
        model.server = server
        SharedStore.saveLastSample(sample(), server: server, in: store)
        model.server = "other.example:8897"
        XCTAssertNil(store.data(forKey: SharedStore.lastSampleKey))
        XCTAssertEqual(store.string(forKey: SharedStore.serverKey), "other.example:8897")
    }

    func testAddressMigratesToGroupOnce() {
        let legacy = defaults()
        let shared = defaults()
        legacy.set(server, forKey: SharedStore.serverKey)
        XCTAssertTrue(SharedStore.migrateAddress(from: legacy, to: shared))
        XCTAssertEqual(shared.string(forKey: SharedStore.serverKey), server)
        XCTAssertNil(legacy.string(forKey: SharedStore.serverKey))
        XCTAssertEqual(NowModel(defaults: shared).server, server)
        // Une adresse déjà dans le groupe n'est pas écrasée par une ancienne.
        legacy.set("old.example:8897", forKey: SharedStore.serverKey)
        XCTAssertFalse(SharedStore.migrateAddress(from: legacy, to: shared))
        XCTAssertEqual(shared.string(forKey: SharedStore.serverKey), server)
        XCTAssertFalse(SharedStore.migrateAddress(from: legacy, to: shared))
    }

    // MARK: - Rendus hors écran (TEST_RUNNER_RENDER_DIR)

    private func render(_ entry: PhoneWidgetEntry, family: WidgetFamily, size: CGSize, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else {
            throw XCTSkip("RENDER_DIR non défini")
        }
        let accessory = family == .accessoryRectangular || family == .accessoryCircular
        let view = PhoneWidgetView(entry: entry, family: family)
            .padding(accessory ? 0 : 16)
            .frame(width: size.width, height: size.height)
            .background(accessory ? Color.clear : Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(12)
            .background(Color(uiColor: .systemBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let data = try XCTUnwrap(renderer.uiImage?.pngData())
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func liveEntry(stale: Bool = false, export: Bool = false) -> PhoneWidgetEntry {
        var now = sample()
        if export { now.outputHome = 900; now.ct = -500; now.gridToHome = 0 }
        return PhoneWidgetEntry(date: date, content: .sample(PhoneWidgetSample(now, stale: stale)))
    }

    func testRenderWidgets() throws {
        let small = CGSize(width: 170, height: 170)
        let medium = CGSize(width: 364, height: 170)
        try render(liveEntry(), family: .systemSmall, size: small, name: "widget-small")
        try render(liveEntry(stale: true), family: .systemSmall, size: small, name: "widget-small-stale")
        try render(liveEntry(), family: .systemMedium, size: medium, name: "widget-medium")
        try render(liveEntry(stale: true, export: true), family: .systemMedium, size: medium,
                   name: "widget-medium-stale-export")
        try render(PhoneWidgetEntry(date: date, content: .notConfigured), family: .systemSmall, size: small,
                   name: "widget-small-not-configured")
        try render(liveEntry(), family: .accessoryRectangular, size: CGSize(width: 172, height: 76),
                   name: "widget-rectangular")
        try render(liveEntry(), family: .accessoryCircular, size: CGSize(width: 76, height: 76),
                   name: "widget-circular")
    }
}
