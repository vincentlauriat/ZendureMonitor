import Foundation

/// `yyyy-MM-dd` day keys, the one format used for stored days, history files,
/// deep links and CSV exports. Always POSIX locale and gregorian calendar, so
/// the user's language or calendar settings can never change a key; the time
/// zone is explicit (local by default, UTC where a key must not shift).
public enum DayKey {
    /// Key of the day containing `date` in `timeZone`.
    public static func string(from date: Date, in timeZone: TimeZone = .current) -> String {
        formatter(for: timeZone).string(from: date)
    }

    /// Midnight (in `timeZone`) of the day named by `key`, nil if malformed.
    public static func date(from key: String, in timeZone: TimeZone = .current) -> Date? {
        formatter(for: timeZone).date(from: key)
    }

    /// Moment à partir duquel une lecture voit le jour entier. Une heure de
    /// marge : les derniers relevés arrivent après minuit.
    public static func settled(_ key: String) -> Date? {
        date(from: key).flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) }?.addingTimeInterval(3600)
    }

    /// One formatter per time zone, created on first use. DateFormatter is
    /// thread-safe for formatting and parsing; only the cache needs the lock.
    static func formatter(for timeZone: TimeZone) -> DateFormatter {
        cache.withLock { formatters in
            if let formatter = formatters[timeZone.identifier] { return formatter }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            formatters[timeZone.identifier] = formatter
            return formatter
        }
    }

    private static let cache = FormatterCache()

    private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [String: DateFormatter] = [:]

        func withLock<T>(_ body: (inout [String: DateFormatter]) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(&formatters)
        }
    }
}
