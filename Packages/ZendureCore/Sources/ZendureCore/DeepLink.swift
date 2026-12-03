import Foundation

/// Destinations reachable through the `zendure-monitor://` URL scheme
/// (widgets, Shortcuts, Terminal `open`).
///
/// - `zendure-monitor://dashboard`
/// - `zendure-monitor://history`
/// - `zendure-monitor://history/day?date=YYYY-MM-DD`
/// - `zendure-monitor://sunroad`
public enum DeepLink: Equatable, Sendable {
    case dashboard
    /// History window; `day` (`yyyy-MM-dd`) selects that day in the Day view.
    case history(day: String?)
    case sunroad

    public static let scheme = "zendure-monitor"

    /// nil for another scheme or an unknown destination. A missing or invalid
    /// date on `history/day` still opens the history, without a day.
    public static func parse(_ url: URL) -> DeepLink? {
        guard url.scheme?.lowercased() == scheme, let host = url.host?.lowercased() else { return nil }
        let path = url.path.split(separator: "/").map { $0.lowercased() }
        switch (host, path) {
        case ("dashboard", []): return .dashboard
        case ("sunroad", []): return .sunroad
        case ("history", []): return .history(day: nil)
        case ("history", ["day"]):
            let date = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "date" }?.value
            return .history(day: date.flatMap(validDay))
        default: return nil
        }
    }

    /// The day key if it names a real calendar day (`2026-02-30` is rejected),
    /// compared as text so no time zone can shift it.
    static func validDay(_ text: String) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }
        return text
    }
}

/// CSV of the daily production history exported from the app.
public enum EnergyCSV {
    /// `date,wh` header, one `yyyy-MM-dd,<Wh rounded>` line per day, trailing newline.
    public static func daily(_ days: [(day: String, wh: Double)]) -> String {
        var lines = ["date,wh"]
        lines += days.map { "\($0.day),\(Int($0.wh.rounded()))" }
        return lines.joined(separator: "\n") + "\n"
    }
}
