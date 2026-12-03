import XCTest
import ZendureCore

/// EnergyStore : historique local sur fichiers (un JSON par mois), import non
/// destructif depuis UserDefaults, rétention 730 jours, double écriture des
/// clés héritées pour un retour à une version antérieure.
@MainActor
final class EnergyStoreTests: XCTestCase {

    // MARK: - Fixture

    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EnergyStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        // Rendre lisibles les fichiers bloqués par un test avant de nettoyer.
        if let files = FileManager.default.enumerator(atPath: root.path) {
            for case let file as String in files {
                // 0o755 : un dossier sans bit x ne pourrait plus être vidé.
                try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                       ofItemAtPath: root.appendingPathComponent(file).path)
            }
        }
        if FileManager.default.fileExists(atPath: root.path) {
            XCTAssertNoThrow(try FileManager.default.removeItem(at: root), "dossier de test supprimé")
        }
        super.tearDown()
    }

    private func fileURL(_ month: String) -> URL {
        root.appendingPathComponent(String(month.prefix(4))).appendingPathComponent("\(month).json")
    }

    /// Courbes d'un jour : `minutes` échantillons d'une minute à `solar` W,
    /// à partir de `startMinute` (valeurs exactes en binaire).
    private func curves(_ day: String, solar: Double = 3600, home: Double = 1200,
                        startMinute: Int = 600, minutes: Int = 10) -> DayCurves {
        var curves = DayCurves(day: day)
        let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for minute in 0...minutes {
            curves.ingest(.init(solar: solar, home: home, battery: -600, soc: 50, gridToHome: 100),
                          at: base + Double(minute * 60), minuteOfDay: startMinute + minute,
                          maxDt: 120)
        }
        return curves
    }

    private func legacyDefaults(_ seed: (UserDefaults) -> Void) -> UserDefaults {
        let suite = "energy-store-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        seed(defaults)
        return defaults
    }

    private func encoded(_ curves: DayCurves) -> Data {
        try! JSONEncoder().encode(curves)
    }

    /// Clés énergie d'une suite, pour vérifier qu'aucune n'est touchée.
    private func energyKeys(_ defaults: UserDefaults) -> NSDictionary {
        NSDictionary(dictionary: defaults.dictionaryRepresentation().filter {
            $0.key.hasPrefix("dayCurves-") || $0.key.hasPrefix("energyWh-")
        })
    }

    // MARK: - Aller-retour et format

    func testRoundTripThroughANewStoreInstance() async {
        let day = curves("2026-11-05")
        let store = EnergyStore(root: root)
        let ok = await store.record(day: "2026-11-05", curves: day, solarWh: 4321)
        XCTAssertTrue(ok)

        let reopened = EnergyStore(root: root)
        let readCurves = await reopened.curves(for: "2026-11-05")
        let readWh = await reopened.solarWh(for: "2026-11-05")
        XCTAssertEqual(readCurves, day)
        XCTAssertEqual(readWh, 4321)
    }

    func testOneFilePerMonthWithSchemaVersion() async throws {
        let store = EnergyStore(root: root)
        await store.record(day: "2026-01-31", curves: curves("2026-01-31"), solarWh: 100)
        await store.record(day: "2026-02-01", curves: nil, solarWh: 200)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2026-01").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2026-02").path))
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL("2026-02"))) as! [String: Any]
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(json["month"] as? String, "2026-02")
        let days = json["days"] as! [String: Any]
        XCTAssertEqual(Array(days.keys), ["2026-02-01"])
        XCTAssertEqual((days["2026-02-01"] as? [String: Any])?["solarWh"] as? Double, 200)
    }

    func testWritesMergeInsteadOfReplacing() async {
        let store = EnergyStore(root: root)
        let morning = curves("2026-11-05", startMinute: 480)
        let evening = curves("2026-11-05", startMinute: 1080)
        await store.record(day: "2026-11-05", curves: morning, solarWh: 900)
        await store.record(day: "2026-11-05", curves: evening, solarWh: 300)

        let stored = await EnergyStore(root: root).curves(for: "2026-11-05")
        XCTAssertEqual(stored?.solar.count[480 / 5], morning.solar.count[480 / 5], "matin conservé")
        XCTAssertEqual(stored?.solar.count[1080 / 5], evening.solar.count[1080 / 5], "soir ajouté")
        let wh = await store.solarWh(for: "2026-11-05")
        XCTAssertEqual(wh, 900, "Wh : le maximum")
    }

    func testMalformedDayOrMismatchedCurvesAreNotStored() async {
        let store = EnergyStore(root: root)
        let refused = await store.record(day: "../evil", curves: nil, solarWh: 1)
        XCTAssertFalse(refused)
        await store.record(day: "2026-11-06", curves: curves("2026-11-05"), solarWh: nil)
        let stored = await store.curves(for: "2026-11-06")
        XCTAssertNil(stored, "courbes d'un autre jour ignorées")
    }

    // MARK: - Import depuis UserDefaults

    func testLegacyImportReadsCurvesAndWhWithoutTouchingKeys() async {
        let defaults = legacyDefaults {
            $0.set(self.encoded(self.curves("2026-11-20")), forKey: "dayCurves-2026-11-20")
            $0.set(self.encoded(self.curves("2026-11-21")), forKey: "dayCurves-2026-11-21")
            $0.set(5000.0, forKey: "energyWh-2026-11-21")
            $0.set(1234.0, forKey: "energyWh-2026-09-01")   // au-delà des 15 jours de courbes
            $0.set(Data("garbage".utf8), forKey: "dayCurves-2026-11-22")
        }
        let before = energyKeys(defaults)
        let store = EnergyStore(root: root)

        let report = await store.importLegacy(EnergyStore.LegacySnapshot(defaults: defaults))
        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.legacyDays, 3, "le JSON invalide est ignoré")
        XCTAssertEqual(report.changedDays, 3)
        let imported20 = await store.curves(for: "2026-11-20")
        let wh21 = await store.solarWh(for: "2026-11-21")
        let wh0901 = await store.solarWh(for: "2026-09-01")
        let days = await store.curveDays()
        XCTAssertEqual(imported20, curves("2026-11-20"))
        XCTAssertEqual(wh21, 5000)
        XCTAssertEqual(wh0901, 1234)
        XCTAssertEqual(days, ["2026-11-20", "2026-11-21"])
        XCTAssertEqual(energyKeys(defaults), before, "aucune clé UserDefaults modifiée ni supprimée")
    }

    func testLegacyImportIsIdempotent() async throws {
        let defaults = legacyDefaults {
            $0.set(self.encoded(self.curves("2026-11-20")), forKey: "dayCurves-2026-11-20")
            $0.set(5000.0, forKey: "energyWh-2026-11-20")
        }
        let store = EnergyStore(root: root)
        _ = await store.importLegacy(EnergyStore.LegacySnapshot(defaults: defaults))
        let firstBytes = try Data(contentsOf: fileURL("2026-11"))
        let firstDate = try FileManager.default.attributesOfItem(atPath: fileURL("2026-11").path)[.modificationDate] as? Date

        let second = await store.importLegacy(EnergyStore.LegacySnapshot(defaults: defaults))
        XCTAssertEqual(second.changedDays, 0)
        XCTAssertTrue(second.succeeded)
        XCTAssertEqual(try Data(contentsOf: fileURL("2026-11")), firstBytes)
        let secondDate = try FileManager.default.attributesOfItem(atPath: fileURL("2026-11").path)[.modificationDate] as? Date
        XCTAssertEqual(firstDate, secondDate, "rien n'est réécrit")

        let fresh = await EnergyStore(root: root).importLegacy(EnergyStore.LegacySnapshot(defaults: defaults))
        XCTAssertEqual(fresh.changedDays, 0, "idempotent aussi après relance")
    }

    func testLegacyImportMergesWithExistingStoreData() async {
        let store = EnergyStore(root: root)
        let stored = curves("2026-11-20", startMinute: 480)
        await store.record(day: "2026-11-20", curves: stored, solarWh: 500)
        await store.record(day: "2026-11-21", curves: nil, solarWh: 800)
        let legacy = curves("2026-11-20", startMinute: 1080)
        let defaults = legacyDefaults {
            $0.set(self.encoded(legacy), forKey: "dayCurves-2026-11-20")
            $0.set(300.0, forKey: "energyWh-2026-11-20")
            $0.set(900.0, forKey: "energyWh-2026-11-21")
        }

        _ = await store.importLegacy(EnergyStore.LegacySnapshot(defaults: defaults))
        let merged = await store.curves(for: "2026-11-20")
        XCTAssertEqual(merged, stored.merging(legacy))
        XCTAssertGreaterThan(merged?.solar.count[480 / 5] ?? 0, 0)
        XCTAssertGreaterThan(merged?.solar.count[1080 / 5] ?? 0, 0)
        let wh20 = await store.solarWh(for: "2026-11-20")
        let wh21 = await store.solarWh(for: "2026-11-21")
        XCTAssertEqual(wh20, 500, "le store avait plus")
        XCTAssertEqual(wh21, 900, "l'import avait plus")
    }

    // MARK: - Rétention 730 jours

    func testRetentionKeepsTwoYearsAndPrunesWholeOlderMonths() async {
        // Dates figées (pas dérivées de retentionDays) : passer la constante
        // à 365 doit faire échouer ce test.
        let now = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00Z")!
        let store = EnergyStore(root: root)
        await store.record(day: "2025-10-29", curves: curves("2025-10-29"), solarWh: 1)   // ≈ 400 jours
        await store.record(day: "2024-12-01", curves: nil, solarWh: 2)   // > 730 j mais mois limite
        await store.record(day: "2024-11-03", curves: curves("2024-11-03"), solarWh: 3)   // ≈ 760 jours

        let removed = await store.prune(now: now)
        XCTAssertEqual(removed, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2025-10").path), "400 jours : gardé")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2024-12").path), "mois limite gardé entier")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL("2024-11").path), "760 jours : supprimé")
        let days = await store.curveDays()
        XCTAssertEqual(days, ["2025-10-29"])
        let wh = await EnergyStore(root: root).solarWh(for: "2024-11-03")
        XCTAssertNil(wh)
    }

    func testClockJumpNeverPrunesTheNewestMonth() async {
        // Horloge avancée de 3 ans : toutes les données (≈ 2 ans) sont « hors
        // fenêtre ». Rien ne doit disparaître.
        let jumped = ISO8601DateFormatter().date(from: "2029-12-03T12:00:00Z")!
        let store = EnergyStore(root: root)
        await store.record(day: "2025-01-10", curves: nil, solarWh: 1)
        await store.record(day: "2026-11-20", curves: curves("2026-11-20"), solarWh: 2)

        let removed = await store.prune(now: jumped)
        XCTAssertEqual(removed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2026-11").path), "mois le plus récent gardé")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2025-01").path), "rien supprimé si tout est hors fenêtre")
    }

    func testPruneKeepsNewestMonthEvenWhenOthersExpire() async {
        let now = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00Z")!
        let store = EnergyStore(root: root)
        await store.record(day: "2024-01-10", curves: nil, solarWh: 1)   // périmé
        await store.record(day: "2026-11-20", curves: nil, solarWh: 2)   // récent
        let removed = await store.prune(now: now)
        XCTAssertEqual(removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL("2024-01").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL("2026-11").path))
    }

    // MARK: - Magasin désactivé

    func testDisabledStoreDoesNoIOAndNeverSetsImportFlag() async {
        let store = EnergyStore(root: nil)
        let ok = await store.record(day: "2026-11-20", curves: curves("2026-11-20"), solarWh: 1)
        XCTAssertFalse(ok)
        let read = await store.curves(for: "2026-11-20")
        let days = await store.curveDays()
        let pruned = await store.prune(now: Date())
        let report = await store.importLegacy(.init(solarWh: ["2026-11-20": 5]))
        XCTAssertNil(read)
        XCTAssertEqual(days, [])
        XCTAssertEqual(pruned, 0)
        XCTAssertFalse(report.succeeded)

        let defaults = legacyDefaults { $0.set(5.0, forKey: "energyWh-\(self.dayKey(-1))") }
        let monitor = Monitor(defaults: defaults, transport: MonitorBehaviourTests.FakeTransport(),
                              now: { self.t0 }, notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: MonitorBehaviourTests.FakeCredentials(),
                              energyStore: store, startLoops: false)
        await monitor.energyStoreSettled()
        XCTAssertEqual(defaults.object(forKey: "energyStoreVersion") as? Int, nil, "import non marqué fait")
        let monitorDays = await monitor.loadCurveDays()
        XCTAssertEqual(monitorDays, [dayKey(0)], "vue vide : seulement aujourd'hui")
        XCTAssertEqual(defaults.double(forKey: "energyWh-\(dayKey(-1))"), 5, "clés UserDefaults intactes")
    }

    func testRetentionConstantIsTwoYears() {
        XCTAssertEqual(EnergyStore.retentionDays, 730)
    }

    // MARK: - Fichiers abîmés

    func testCorruptMonthIsSetAsideNeverOverwritten() async throws {
        let garbage = Data("{ not json".utf8)
        try FileManager.default.createDirectory(at: fileURL("2026-11").deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try garbage.write(to: fileURL("2026-11"))

        let store = EnergyStore(root: root)
        let unreadable = await store.curves(for: "2026-11-05")
        XCTAssertNil(unreadable, "illisible : ignoré, pas de plantage")
        let ok = await store.record(day: "2026-11-06", curves: curves("2026-11-06"), solarWh: 10)
        XCTAssertTrue(ok)

        let aside = fileURL("2026-11").appendingPathExtension("corrupt")
        XCTAssertEqual(try Data(contentsOf: aside), garbage, "octets d'origine conservés")
        let fresh = await EnergyStore(root: root).curves(for: "2026-11-06")
        XCTAssertNotNil(fresh)
    }

    func testSecondCorruptionDoesNotOverwriteFirstQuarantine() async throws {
        try FileManager.default.createDirectory(at: fileURL("2026-11").deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let aside = fileURL("2026-11").appendingPathExtension("corrupt")
        try Data("first".utf8).write(to: aside)
        try Data("second".utf8).write(to: fileURL("2026-11"))

        _ = await EnergyStore(root: root).curves(for: "2026-11-05")
        XCTAssertEqual(try Data(contentsOf: aside), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: fileURL("2026-11").appendingPathExtension("corrupt2")), Data("second".utf8))
    }

    func testMonthFromNewerSchemaIsLeftUntouched() async throws {
        let future = Data(#"{"schemaVersion":99,"month":"2026-11","payload":"opaque"}"#.utf8)
        try FileManager.default.createDirectory(at: fileURL("2026-11").deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try future.write(to: fileURL("2026-11"))

        let store = EnergyStore(root: root)
        let ok = await store.record(day: "2026-11-06", curves: curves("2026-11-06"), solarWh: 10)
        XCTAssertFalse(ok, "écriture refusée")
        XCTAssertEqual(try Data(contentsOf: fileURL("2026-11")), future)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL("2026-11").appendingPathExtension("corrupt").path))
    }

    func testUnreadableMonthBlocksWrites() async throws {
        let store = EnergyStore(root: root)
        await store.record(day: "2026-11-05", curves: curves("2026-11-05"), solarWh: 10)
        let original = try Data(contentsOf: fileURL("2026-11"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL("2026-11").path)

        let other = EnergyStore(root: root)
        let ok = await other.record(day: "2026-11-06", curves: nil, solarWh: 20)
        XCTAssertFalse(ok, "jamais écraser un mois qu'on n'a pas pu lire")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL("2026-11").path)
        XCTAssertEqual(try Data(contentsOf: fileURL("2026-11")), original)
    }

    func testMonthRewrittenByAnotherProcessIsMergedBeforeWriting() async throws {
        let first = EnergyStore(root: root)
        let second = EnergyStore(root: root)
        await first.record(day: "2026-11-05", curves: nil, solarWh: 10)
        _ = await second.solarWh(for: "2026-11-05")   // `second` met le mois en cache
        // Écart de date de modification garanti avant l'écriture concurrente.
        try await Task.sleep(nanoseconds: 20_000_000)
        await first.record(day: "2026-11-07", curves: nil, solarWh: 70)
        await second.record(day: "2026-11-06", curves: nil, solarWh: 60)

        let reopened = EnergyStore(root: root)
        let wh5 = await reopened.solarWh(for: "2026-11-05")
        let wh6 = await reopened.solarWh(for: "2026-11-06")
        let wh7 = await reopened.solarWh(for: "2026-11-07")
        XCTAssertEqual([wh5, wh6, wh7], [10, 60, 70])
    }

    // MARK: - Monitor : import, double écriture, retour en arrière

    private let t0 = ISO8601DateFormatter().date(from: "2026-06-21T12:00:00Z")!

    private func dayKey(_ offset: Int) -> String {
        Monitor.dayKey(Calendar.current.date(byAdding: .day, value: offset, to: t0)!)
    }

    /// Monitor en mode Cloud (un appareil « K1 ») avec un store sur `root`.
    private func makeMonitor(_ defaults: UserDefaults,
                             clock: MonitorBehaviourTests.Clock) -> Monitor {
        defaults.set("cloud", forKey: "connectionMode")
        let monitor = Monitor(defaults: defaults, transport: MonitorBehaviourTests.FakeTransport(),
                              now: { clock.now },
                              notifier: MonitorBehaviourTests.FakeNotifier(),
                              widgets: MonitorBehaviourTests.FakeWidgets(),
                              credentials: MonitorBehaviourTests.FakeCredentials(),
                              energyStore: EnergyStore(root: root),
                              startLoops: false)
        monitor.cloudPhase = .live
        monitor.cloudDevices = [ZendureDevice(deviceKey: "K1", productKey: "p", productModel: nil,
                                              deviceName: "Device K1", snNumber: "SN-K1", ip: nil)]
        return monitor
    }

    private func ingest(_ monitor: Monitor, clock: MonitorBehaviourTests.Clock,
                        polls: Int, every seconds: TimeInterval = 30) async {
        for poll in 0..<polls {
            if poll > 0 { clock.advance(seconds) }
            var state = CloudDeviceState()
            state.solarInputPower = 3600
            state.outputHomePower = 1200
            state.electricLevel = 50
            state.lastUpdate = clock.now
            monitor.cloudStates["K1"] = state
            await monitor.refresh()
        }
    }

    func testMonitorImportsLegacyKeysAndSetsFlag() async {
        let defaults = legacyDefaults {
            $0.set(self.encoded(self.curves(self.dayKey(-2))), forKey: "dayCurves-\(self.dayKey(-2))")
            $0.set(4000.0, forKey: "energyWh-\(self.dayKey(-2))")
        }
        let monitor = makeMonitor(defaults, clock: .init(t0))
        await monitor.energyStoreSettled()

        XCTAssertEqual(defaults.integer(forKey: "energyStoreVersion"), 1)
        let curves = await monitor.loadDayCurves(for: dayKey(-2))
        XCTAssertEqual(curves, self.curves(dayKey(-2)))
        let wh = await EnergyStore(root: root).solarWh(for: dayKey(-2))
        XCTAssertEqual(wh, 4000)
        XCTAssertNotNil(defaults.data(forKey: "dayCurves-\(dayKey(-2))"), "clé conservée")
    }

    func testDualWriteKeepsEveryLegacyKeyAndFillsTheStore() async {
        let defaults = legacyDefaults { _ in }
        let clock = MonitorBehaviourTests.Clock(t0)
        let monitor = makeMonitor(defaults, clock: clock)
        await ingest(monitor, clock: clock, polls: 3)
        await monitor.energyStoreSettled()

        let today = dayKey(0)
        for prefix in ["energyWh-", "storedWh-", "gridWh-", "peakW-", "homePeakW-",
                       "solarCurve-", "homeCurve-", "dayCurves-"] {
            XCTAssertNotNil(defaults.object(forKey: prefix + today), prefix)
        }
        let stored = await EnergyStore(root: root).curves(for: today)
        XCTAssertEqual(stored?.day, today)
        XCTAssertGreaterThan(stored?.solar.count.reduce(0, +) ?? 0, 0)
        let wh = await EnergyStore(root: root).solarWh(for: today)
        XCTAssertNotNil(wh)
    }

    func testDowngradeLegacyReaderStillSeesTodaysData() async throws {
        let defaults = legacyDefaults { _ in }
        let clock = MonitorBehaviourTests.Clock(t0)
        let monitor = makeMonitor(defaults, clock: clock)
        // Une journée de relevés : deux heures à une minute d'intervalle.
        await ingest(monitor, clock: clock, polls: 120, every: 60)
        await monitor.energyStoreSettled()

        // Lecture façon 2.5.2 : uniquement les clés UserDefaults.
        let today = dayKey(0)
        let data = try XCTUnwrap(defaults.data(forKey: "dayCurves-\(today)"))
        let legacy = try JSONDecoder().decode(DayCurves.self, from: data)
        XCTAssertEqual(legacy.day, today)
        XCTAssertEqual(legacy.solarWh, monitor.todayCurves.solarWh, accuracy: 60, "au plus une minute de retard")
        XCTAssertEqual(defaults.double(forKey: "energyWh-\(today)"), monitor.energyTodayWh)
        XCTAssertGreaterThan(defaults.double(forKey: "energyWh-\(today)"), 0)

        // Une instance qui ne connaît que UserDefaults (store vide) relit le jour.
        let otherRoot = root.appendingPathComponent("other", isDirectory: true)
        let reader = Monitor(defaults: defaults, transport: MonitorBehaviourTests.FakeTransport(),
                             now: { clock.now }, notifier: MonitorBehaviourTests.FakeNotifier(),
                             widgets: MonitorBehaviourTests.FakeWidgets(),
                             credentials: MonitorBehaviourTests.FakeCredentials(),
                             energyStore: EnergyStore(root: otherRoot), startLoops: false)
        await reader.energyStoreSettled()   // avant le nettoyage de `root`
        XCTAssertEqual(reader.energyTodayWh, monitor.energyTodayWh)
        XCTAssertEqual(reader.todayCurves.solar.count, legacy.solar.count)
    }

    func testDaysWrittenDuringADowngradeAreMergedOnReupgrade() async {
        // 2.6 a déjà importé (drapeau posé), puis 2.5.2 a écrit un jour en
        // UserDefaults seulement : le relancement de 2.6 doit le récupérer.
        let defaults = legacyDefaults {
            $0.set(1, forKey: "energyStoreVersion")
            $0.set(self.encoded(self.curves(self.dayKey(-1))), forKey: "dayCurves-\(self.dayKey(-1))")
            $0.set(2500.0, forKey: "energyWh-\(self.dayKey(-1))")
        }
        let monitor = makeMonitor(defaults, clock: .init(t0))
        await monitor.energyStoreSettled()
        let curves = await monitor.loadDayCurves(for: dayKey(-1))
        XCTAssertEqual(curves, self.curves(dayKey(-1)))
        let wh = await EnergyStore(root: root).solarWh(for: dayKey(-1))
        XCTAssertEqual(wh, 2500)
    }

    func testCurveDaysComeFromTheStoreNotFromAUserDefaultsScan() async {
        let defaults = legacyDefaults { _ in }
        let monitor = makeMonitor(defaults, clock: .init(t0))
        await monitor.energyStoreSettled()
        // Clé apparue après l'import : un parcours UserDefaults la verrait.
        defaults.set(encoded(curves(dayKey(-3))), forKey: "dayCurves-\(dayKey(-3))")
        await EnergyStore(root: root).record(day: dayKey(-5), curves: curves(dayKey(-5)), solarWh: nil)

        let days = await monitor.loadCurveDays()
        XCTAssertEqual(days, [dayKey(-5), dayKey(0)])
    }

    func testDayTotalsReadPastDaysFromTheStoreAndTodayFromMemory() async {
        let defaults = legacyDefaults { _ in }
        let clock = MonitorBehaviourTests.Clock(t0)
        let monitor = makeMonitor(defaults, clock: clock)
        await ingest(monitor, clock: clock, polls: 3)
        await monitor.energyStoreSettled()
        // 400 jours en arrière : au-delà des 90/15 jours des clés UserDefaults.
        let old = dayKey(-400)
        await EnergyStore(root: root).record(day: old, curves: curves(old), solarWh: 1)
        // Un autre store (même dossier) a écrit : le Monitor relit son index au besoin.
        let reopened = Monitor(defaults: defaults, transport: MonitorBehaviourTests.FakeTransport(),
                               now: { clock.now }, notifier: MonitorBehaviourTests.FakeNotifier(),
                               widgets: MonitorBehaviourTests.FakeWidgets(),
                               credentials: MonitorBehaviourTests.FakeCredentials(),
                               energyStore: EnergyStore(root: root), startLoops: false)
        await reopened.energyStoreSettled()

        let totals = await reopened.loadDayTotals(for: [old, dayKey(-1), dayKey(0)])
        XCTAssertEqual(totals[old], DayTotals(curves: curves(old)))
        XCTAssertNil(totals[dayKey(-1)])
        XCTAssertEqual(totals[dayKey(0)], DayTotals(curves: reopened.todayCurves))
    }
}
