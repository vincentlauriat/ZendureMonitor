import Foundation

/// Time axis of a day chart. `DayCurves` stores its 5-minute buckets by wall
/// clock (always 288), while a chart axis runs on real time: 23 or 25 hours
/// on clock-change days. This maps each real 5-minute slot to its bucket.
///
/// In spring the skipped hour has no slot. In autumn the repeated hour has
/// two, and both show the same bucket: it holds the average of the two passes. While
/// the first pass is under way, its values therefore also show one hour ahead.
public struct DayAxis: Equatable {
    private static let step = TimeInterval(DayCurves.bucketMinutes * 60)

    /// First instant of the day (01:00 where the clock change skips midnight).
    public let midnight: Date
    /// Bucket of each real slot, in order from midnight.
    public let buckets: [Int]

    /// Today's axis when `day` is malformed.
    public init(day: String, timeZone: TimeZone = .current) {
        self.init(containing: DayKey.date(from: day, in: timeZone) ?? Date(), timeZone: timeZone)
    }

    public init(containing date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let interval = calendar.dateInterval(of: .day, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 24 * 3600)
        midnight = interval.start
        let time = calendar.dateComponents([.hour, .minute], from: interval.start)
        let first = ((time.hour ?? 0) * 60 + (time.minute ?? 0)) / DayCurves.bucketMinutes

        // One lookup per day rather than one per slot: charts build this on each render.
        var changeSlot = Int.max
        var shift = 0
        if let change = timeZone.nextDaylightSavingTimeTransition(after: interval.start), change < interval.end {
            changeSlot = Int(change.timeIntervalSince(interval.start) / Self.step)
            shift = (timeZone.secondsFromGMT(for: change) - timeZone.secondsFromGMT(for: interval.start)) / Int(Self.step)
        }
        buckets = (0..<Int(interval.duration / Self.step)).map {
            min(max(0, first + ($0 >= changeSlot ? $0 + shift : $0)), DayCurves.bucketCount - 1)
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

    /// Bucket value at `date`, nil outside the day or when not measured.
    public func value(at date: Date, in means: [Double?]) -> Double? {
        guard let slot = slot(at: date), means.indices.contains(buckets[slot]) else { return nil }
        return means[buckets[slot]]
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
