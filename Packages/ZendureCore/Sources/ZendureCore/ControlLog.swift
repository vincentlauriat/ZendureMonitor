import Foundation

/// One write to one device, as the "Adjust Limits" sheet sent it.
public struct ControlLogEntry: Codable, Identifiable, Equatable, Sendable {
    public enum Result: String, Codable, Sendable {
        case succeeded
        case failed
        /// An earlier device of the same series failed: never sent.
        case notAttempted
    }

    public var id: UUID
    public var date: Date
    public var deviceID: String
    public var deviceName: String
    public var property: LimitProperty
    /// Value read on the device just before the series, wire units; nil if unknown.
    public var from: Int?
    public var to: Int
    public var result: Result
    /// Error text when the write failed.
    public var message: String?
    /// True when the entry comes from "Restore Previous Values".
    public var isRestore: Bool

    public init(id: UUID = UUID(), date: Date, deviceID: String, deviceName: String,
                property: LimitProperty, from: Int?, to: Int, result: Result,
                message: String? = nil, isRestore: Bool = false) {
        self.id = id
        self.date = date
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.property = property
        self.from = from
        self.to = to
        self.result = result
        self.message = message
        self.isRestore = isRestore
    }

    /// The change that puts the previous value back on this device. Nil when
    /// the write did not succeed, the previous value is unknown or equal, or
    /// outside what the controls can send (e.g. feed-in 0 = disabled).
    public var restoreChange: LimitChange? {
        guard result == .succeeded, let from, from != to, property.accepts(from) else { return nil }
        return LimitChange(property: property, value: from)
    }

    /// One entry per targeted device, in order: written, failed, or not attempted.
    public static func entries(for change: LimitChange,
                               targets: [(id: String, name: String, from: Int?)],
                               done: Int, failureMessage: String?,
                               date: Date, isRestore: Bool = false) -> [ControlLogEntry] {
        targets.enumerated().map { index, target in
            let result: Result
            var message: String?
            if index < done {
                result = .succeeded
            } else if index == done, let failureMessage {
                result = .failed
                message = failureMessage
            } else {
                result = .notAttempted
            }
            return ControlLogEntry(date: date, deviceID: target.id, deviceName: target.name,
                                   property: change.property, from: target.from, to: change.value,
                                   result: result, message: message, isRestore: isRestore)
        }
    }
}

/// Dated log of battery writes, kept as JSON (last `capacity` entries).
/// `url == nil`: in memory only, no disk I/O (tests, previews).
public final class ControlLog {
    public static let capacity = 200

    /// Oldest first.
    public private(set) var entries: [ControlLogEntry] = []
    public let url: URL?

    public init(url: URL?) {
        self.url = url
        load()
    }

    /// `~/Library/Application Support/ZendureMonitor/control-log.json`.
    public static func applicationSupport() -> ControlLog {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return ControlLog(url: base?.appendingPathComponent("ZendureMonitor/control-log.json"))
    }

    public func append(_ new: [ControlLogEntry]) {
        guard !new.isEmpty else { return }
        entries.append(contentsOf: new)
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        save()
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func load() {
        guard let url, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([ControlLogEntry].self, from: data) {
            entries = Array(decoded.suffix(Self.capacity))
        } else {
            // Unreadable: set aside rather than overwrite it on the next write.
            let aside = url.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Self.encoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            // Best effort: the write itself already happened; the log stays in memory.
        }
    }
}
