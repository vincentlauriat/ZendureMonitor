import XCTest
import ZendureCore

/// Journal daté des écritures batterie (feuille « Ajuster les limites… »).
final class ControlLogTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ControlLogTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var file: URL { dir.appendingPathComponent("control-log.json") }
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ to: Int, from: Int? = 100, property: LimitProperty = .minSoc,
                       result: ControlLogEntry.Result = .succeeded) -> ControlLogEntry {
        ControlLogEntry(date: date, deviceID: "192.168.1.10", deviceName: "SN123",
                        property: property, from: from, to: to, result: result)
    }

    func testEntriesPersistAcrossInstances() {
        let log = ControlLog(url: file)
        log.append([entry(200), entry(300)])
        let reopened = ControlLog(url: file)
        XCTAssertEqual(reopened.entries, log.entries)
        XCTAssertEqual(reopened.entries.map(\.to), [200, 300])
        XCTAssertEqual(reopened.entries.first?.date, date)
    }

    func testKeepsOnlyTheLastTwoHundredEntries() {
        let log = ControlLog(url: file)
        log.append((0..<150).map { entry($0) })
        log.append((150..<250).map { entry($0) })
        XCTAssertEqual(ControlLog.capacity, 200)
        XCTAssertEqual(log.entries.count, 200)
        XCTAssertEqual(log.entries.first?.to, 50)
        XCTAssertEqual(log.entries.last?.to, 249)
        XCTAssertEqual(ControlLog(url: file).entries.count, 200)
    }

    func testInMemoryLogDoesNoIO() {
        let log = ControlLog(url: nil)
        log.append([entry(200)])
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testCorruptFileIsSetAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let log = ControlLog(url: file)
        XCTAssertTrue(log.entries.isEmpty)
        let aside = file.appendingPathExtension("corrupt")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
        log.append([entry(200)])
        XCTAssertEqual(ControlLog(url: file).entries.count, 1)
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
    }

    // MARK: - Rétablir

    func testRestoreSendsThePreviousValueToThatDevice() {
        let e = entry(300, from: 125)
        XCTAssertEqual(e.restoreChange, LimitChange(property: .minSoc, value: 125))
        XCTAssertEqual(e.restoreChange?.payload, ["minSoc": 125])
    }

    func testRestoreRoundTripsPercentThroughTenths() {
        // socMin lu en % (12,5) → 125 dixièmes : c'est ce qui sera renvoyé.
        let from = LimitSnapshot(socMin: 12.5).wireValue(.minSoc)
        let e = entry(300, from: from)
        XCTAssertEqual(e.restoreChange?.payload, ["minSoc": 125])
    }

    func testRestoreGoesThroughTheSameConfirmations() {
        // Rétablir une réserve au-dessus du niveau actuel → même alerte.
        let reserve = entry(100, from: 400).restoreChange!
        XCTAssertEqual(reserve.confirmation(targetLevels: [30]), .reserveChargesFromGrid)
        let feedIn = entry(2, from: 1, property: .gridReverse).restoreChange!
        XCTAssertEqual(feedIn.confirmation(targetLevels: [30]), .enableFeedIn)
        let zero = entry(800, from: 0, property: .outputLimit).restoreChange!
        XCTAssertEqual(zero.confirmation(targetLevels: [30]), .zeroLimit)
    }

    func testNoRestoreWhenNotRestorable() {
        XCTAssertNil(entry(300, from: nil).restoreChange, "valeur précédente inconnue")
        XCTAssertNil(entry(300, from: 300).restoreChange, "rien à rétablir")
        XCTAssertNil(entry(300, result: .failed).restoreChange, "écriture échouée : rien n'a changé")
        XCTAssertNil(entry(300, result: .notAttempted).restoreChange)
        XCTAssertNil(entry(1, from: 0, property: .gridReverse).restoreChange,
                     "0 (désactivée) n'est jamais envoyé par les contrôles")
    }

    func testEntriesForASeriesThatFailedHalfway() {
        let change = LimitChange.outputLimit(watts: 600)
        let entries = ControlLogEntry.entries(
            for: change,
            targets: [("a", "SF1", 800), ("b", "SF2", 700), ("c", "SF3", nil)],
            done: 1, failureMessage: "timeout", date: date)
        XCTAssertEqual(entries.map(\.result), [.succeeded, .failed, .notAttempted])
        XCTAssertEqual(entries.map(\.from), [800, 700, nil])
        XCTAssertEqual(entries.map(\.to), [600, 600, 600])
        XCTAssertEqual(entries[1].message, "timeout")
        XCTAssertNil(entries[0].message)
        XCTAssertTrue(entries.allSatisfy { $0.property == .outputLimit && !$0.isRestore })
    }

    func testEntriesForASuccessfulRestore() {
        let entries = ControlLogEntry.entries(for: .feedIn(2), targets: [("a", "SF1", 1)],
                                              done: 1, failureMessage: nil, date: date, isRestore: true)
        XCTAssertEqual(entries.map(\.result), [.succeeded])
        XCTAssertTrue(entries[0].isRestore)
    }

    func testFileFormatIsReadableJSON() throws {
        let log = ControlLog(url: file)
        log.append([entry(200)])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]]
        let first = try XCTUnwrap(json?.first)
        XCTAssertEqual(first["property"] as? String, "minSoc")
        XCTAssertEqual(first["from"] as? Int, 100)
        XCTAssertEqual(first["to"] as? Int, 200)
        XCTAssertEqual(first["result"] as? String, "succeeded")
        XCTAssertEqual(first["deviceID"] as? String, "192.168.1.10")
        XCTAssertNotNil(first["date"] as? String)
    }
}
