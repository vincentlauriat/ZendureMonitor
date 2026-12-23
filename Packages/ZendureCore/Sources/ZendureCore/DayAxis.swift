import Foundation

/// Time axis of a day chart. `DayCurves` stores its 5-minute buckets by wall
/// clock (always 288), while a chart axis runs on real time: 23 or 25 hours
/// on clock-change days. This maps each real 5-minute slot to its bucket.
///
/// In spring the skipped hour has no slot. In autumn the repeated hour has
/// two, and both show the same bucket: it holds the average of the two passes.
public struct DayAxis: Equatable {
    private static let step = TimeInterval(DayCurves.bucketMinutes * 60)

    public let midnight: Date
    /// Bucket of each real slot, in order from midnight.
    public let buckets: [Int]

    /// Today's axis when `day` is malformed.
    public init(day: String, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = DayKey.date(from: day, in: timeZone) ?? calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 1, to: midnight) ?? midnight.addingTimeInterval(24 * 3600)
        self.midnight = midnight

        // One lookup per day rather than one per slot: charts build this on each render.
        var changeSlot = Int.max
        var shift = 0
        if let change = timeZone.nextDaylightSavingTimeTransition(after: midnight), change < end {
            changeSlot = Int(change.timeIntervalSince(midnight) / Self.step)
            shift = (timeZone.secondsFromGMT(for: change) - timeZone.secondsFromGMT(for: midnight)) / Int(Self.step)
        }
        buckets = (0..<Int(end.timeIntervalSince(midnight) / Self.step)).map {
            min(max(0, $0 >= changeSlot ? $0 + shift : $0), DayCurves.bucketCount - 1)
        }
    }

    public var domain: ClosedRange<Date> { midnight...date(ofSlot: buckets.count) }

    public func date(ofSlot slot: Int) -> Date { midnight.addingTimeInterval(Double(slot) * Self.step) }

    /// Slot containing `date`, nil outside the day.
    public func slot(at date: Date) -> Int? {
        let slot = Int((date.timeIntervalSince(midnight) / Self.step).rounded(.down))
        return buckets.indices.contains(slot) ? slot : nil
    }

    /// Bucket values laid out by real slot.
    public func values(_ means: [Double?]) -> [Double?] {
        buckets.map { means.indices.contains($0) ? means[$0] : nil }
    }

    /// Tick marks every `hours` on the wall clock (0:00, 3:00…), closing
    /// midnight included; a repeated hour is marked once.
    public func hourMarks(every hours: Int) -> [Date] {
        let perMark = hours * 60 / DayCurves.bucketMinutes
        var seen = Set<Int>()
        return buckets.enumerated()
            .filter { $0.element % perMark == 0 && seen.insert($0.element).inserted }
            .map { date(ofSlot: $0.offset) } + [domain.upperBound]
    }
}
