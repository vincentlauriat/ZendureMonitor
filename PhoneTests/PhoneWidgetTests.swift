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

    private func defaults() -> UserDefaults { suite().defaults }

    /// UserDefaults et nom de leur domaine persistant.
    private func suite() -> (defaults: UserDefaults, name: String) {
        let name = "widget-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func stored(_ suite: (defaults: UserDefaults, name: String)) -> String? {
        suite.defaults.persistentDomain(forName: suite.name)?[SharedStore.serverKey] as? String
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

    func testRefusedTokenIsShownDespiteLastSample() async {
        let store = defaults()
        SharedStore.saveLastSample(sample(), server: server, in: store)
        let entry = await PhoneWidgetLoader.entry(date: date, address: server, defaults: store) {
            throw CollectorClient.Failure.unauthorized
        }
        XCTAssertEqual(entry.content, .unavailable("Jeton refusé par le collecteur"))
    }

    func testUnreadableKeychainFallsBackWithoutRefusal() async {
        let store = defaults()
        let none = await PhoneWidgetLoader.entry(date: date, address: server, defaults: store) {
            throw PhoneWidgetLoader.TokenUnavailable()
        }
        XCTAssertEqual(none.content, .unavailable("Collecteur injoignable"))
        SharedStore.saveLastSample(sample(), server: server, in: store)
        let last = await PhoneWidgetLoader.entry(date: date, address: server, defaults: store) {
            throw PhoneWidgetLoader.TokenUnavailable()
        }
        guard case .sample(let shown) = last.content else { return XCTFail("\(last.content)") }
        XCTAssertTrue(shown.stale)
    }

    // MARK: - Timeline

    func testFreshSampleTurnsStaleInTimeline() {
        let entry = liveEntry()
        let entries = PhoneWidgetLoader.timeline(for: entry, address: server)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first, entry)
        // Mesure à ts, entrée à ts + 60 : ancienne à ts + staleAge.
        XCTAssertEqual(entries.last?.date, Date(timeIntervalSince1970: TimeInterval(ts + PhoneWidgetLoader.staleAge)))
        guard case .sample(let later) = entries.last?.content else { return XCTFail("\(entries)") }
        XCTAssertTrue(later.stale)
        XCTAssertEqual(later.measuredAt, Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    func testStaleDateNeverBeforeEntry() {
        // Horloge du collecteur en retard : la mesure semble déjà vieille de 10 min.
        let late = PhoneWidgetEntry(date: date.addingTimeInterval(600), content: liveEntry().content)
        let entries = PhoneWidgetLoader.timeline(for: late, address: server)
        XCTAssertEqual(entries.last?.date, late.date.addingTimeInterval(TimeInterval(PhoneWidgetLoader.staleAge)))
    }

    func testSingleEntryWhenAlreadyStaleDemoOrMessage() {
        XCTAssertEqual(PhoneWidgetLoader.timeline(for: liveEntry(stale: true), address: server).count, 1)
        XCTAssertEqual(PhoneWidgetLoader.timeline(for: PhoneWidgetLoader.demo(date: date), address: " demo ").count, 1)
        let message = PhoneWidgetEntry(date: date, content: .unavailable("Collecteur injoignable"))
        XCTAssertEqual(PhoneWidgetLoader.timeline(for: message, address: server), [message])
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
        let tokens = MemoryTokens("secret")
        let model = NowModel(defaults: store, tokens: tokens.store)
        model.server = server
        XCTAssertTrue(model.hasToken)
        SharedStore.saveLastSample(sample(), server: server, in: store)
        model.server = "other.example:8897"
        XCTAssertNil(store.data(forKey: SharedStore.lastSampleKey))
        XCTAssertEqual(store.string(forKey: SharedStore.serverKey), "other.example:8897")
        // Le jeton de l'ancien hôte est effacé, en mémoire seulement.
        XCTAssertNil(tokens.value)
        XCTAssertFalse(model.hasToken)
    }

    func testAddressMigratesToGroupOnce() {
        let legacy = suite()
        let shared = suite()
        func migrate() -> Bool {
            SharedStore.migrateAddress(from: legacy.defaults, domain: legacy.name,
                                       to: shared.defaults, domain: shared.name, argument: nil)
        }
        legacy.defaults.set(server, forKey: SharedStore.serverKey)
        XCTAssertTrue(migrate())
        XCTAssertEqual(stored(shared), server)
        XCTAssertNil(stored(legacy))
        XCTAssertEqual(NowModel(defaults: shared.defaults, tokens: MemoryTokens().store).server, server)
        // Une adresse déjà dans le groupe n'est pas écrasée par une ancienne,
        // qui est effacée.
        legacy.defaults.set("old.example:8897", forKey: SharedStore.serverKey)
        XCTAssertFalse(migrate())
        XCTAssertEqual(stored(shared), server)
        XCTAssertNil(stored(legacy))
        XCTAssertFalse(migrate())
    }

    func testLaunchArgumentIsPersistedInGroup() {
        // `-collectorServer demo` : l'app lirait « demo » partout (domaine des
        // arguments) ; seul le domaine persistant du groupe compte pour le widget.
        let legacy = suite()
        let shared = suite()
        legacy.defaults.set("old.example:8897", forKey: SharedStore.serverKey)
        XCTAssertTrue(SharedStore.migrateAddress(from: legacy.defaults, domain: legacy.name,
                                                 to: shared.defaults, domain: shared.name, argument: "demo"))
        XCTAssertEqual(stored(shared), "demo")
        XCTAssertNil(stored(legacy))
        // Groupe déjà réglé sur un autre collecteur : l'argument l'emporte, une fois.
        shared.defaults.set(server, forKey: SharedStore.serverKey)
        XCTAssertTrue(SharedStore.migrateAddress(from: legacy.defaults, domain: legacy.name,
                                                 to: shared.defaults, domain: shared.name, argument: "demo"))
        XCTAssertEqual(stored(shared), "demo")
        XCTAssertFalse(SharedStore.migrateAddress(from: legacy.defaults, domain: legacy.name,
                                                  to: shared.defaults, domain: shared.name, argument: "demo"))
    }

    func testNothingMigratesWithoutAddress() {
        let legacy = suite()
        let shared = suite()
        XCTAssertFalse(SharedStore.migrateAddress(from: legacy.defaults, domain: legacy.name,
                                                  to: shared.defaults, domain: shared.name, argument: nil))
        XCTAssertNil(stored(shared))
    }

    // MARK: - Rendus hors écran (TEST_RUNNER_RENDER_DIR)

    private func render(_ entry: PhoneWidgetEntry, family: WidgetFamily, size: CGSize, name: String,
                        typeSize: DynamicTypeSize = .large) throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else {
            throw XCTSkip("RENDER_DIR non défini")
        }
        let accessory = family == .accessoryRectangular || family == .accessoryCircular
            || family == .accessoryInline
        let view = PhoneWidgetView(entry: entry, family: family)
            .padding(accessory ? 0 : 16)
            .frame(width: size.width, height: size.height)
            .background(accessory ? Color.clear : Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(12)
            .background(Color(uiColor: .systemBackground))
            .environment(\.dynamicTypeSize, typeSize)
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
        try render(liveEntry(stale: true), family: .accessoryRectangular, size: CGSize(width: 172, height: 76),
                   name: "widget-rectangular-stale")
        try render(liveEntry(), family: .accessoryCircular, size: CGSize(width: 76, height: 76),
                   name: "widget-circular")
        try render(liveEntry(stale: true), family: .accessoryCircular, size: CGSize(width: 76, height: 76),
                   name: "widget-circular-stale")
        try render(liveEntry(), family: .accessoryInline, size: CGSize(width: 260, height: 24),
                   name: "widget-inline")
        try render(liveEntry(stale: true), family: .accessoryInline, size: CGSize(width: 260, height: 24),
                   name: "widget-inline-stale")
    }

    /// Texte très agrandi : rien de coupé dans un cadre qui, lui, ne grandit pas.
    func testRenderWidgetsAtAccessibilitySize() throws {
        let small = CGSize(width: 170, height: 170)
        let medium = CGSize(width: 364, height: 170)
        for (suffix, size) in [("xxl", DynamicTypeSize.xxLarge), ("ax3", .accessibility3)] {
            try render(liveEntry(), family: .systemSmall, size: small, name: "widget-small-\(suffix)", typeSize: size)
            try render(liveEntry(stale: true, export: true), family: .systemMedium, size: medium,
                       name: "widget-medium-stale-export-\(suffix)", typeSize: size)
        }
        try render(PhoneWidgetEntry(date: date, content: .notConfigured), family: .systemSmall, size: small,
                   name: "widget-small-not-configured-ax3", typeSize: .accessibility3)
        try render(liveEntry(), family: .accessoryRectangular, size: CGSize(width: 172, height: 76),
                   name: "widget-rectangular-ax3", typeSize: .accessibility3)
        try render(liveEntry(stale: true), family: .accessoryCircular, size: CGSize(width: 76, height: 76),
                   name: "widget-circular-stale-ax3", typeSize: .accessibility3)
    }
}

/// Jeton en mémoire : les tests ne lisent ni n'effacent jamais le vrai trousseau.
final class MemoryTokens {
    var value: String?

    init(_ value: String? = nil) { self.value = value }

    var store: TokenStore {
        TokenStore(read: { [self] in value.map { .found($0) } ?? .absent },
                   save: { [self] in value = $0; return true },
                   delete: { [self] in value = nil })
    }
}
