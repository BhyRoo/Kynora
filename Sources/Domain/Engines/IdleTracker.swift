import Foundation

/// One look at the Mac: how long ago the last input was, never what it was.
public struct IdleReading: Hashable, Sendable {
    public var at: Date
    /// Seconds since the Mac started, not counting sleep.
    public var uptime: TimeInterval
    public var secondsSinceInput: TimeInterval
    /// Locked, screen saver on or display asleep.
    public var isAway: Bool

    public init(at: Date, uptime: TimeInterval, secondsSinceInput: TimeInterval, isAway: Bool) {
        self.at = at
        self.uptime = uptime
        self.secondsSinceInput = max(0, secondsSinceInput)
        self.isAway = isAway
    }
}

/// Turns regular readings into idle periods. A period is known once the user
/// is back: it runs from the last input before to the first one after.
public struct IdleTracker: Sendable {
    /// A lock or sleep shorter than the limit still counts from here on.
    static let minimumAway: TimeInterval = 60
    private static let tolerance: TimeInterval = 2

    private var last: IdleReading?
    private var lastActive: Date?
    /// The last input in both clocks. macOS may or may not count sleep in
    /// "seconds since", so the input is new only when both clocks say so.
    private var inputAt = Date.distantPast
    private var inputUptime: TimeInterval = 0
    private var wasAway = false

    public init() {}

    /// Returns the period that just ended, if there was one.
    public mutating func observe(_ reading: IdleReading, limitMinutes: Int) -> DateInterval? {
        let readAt = reading.at.addingTimeInterval(-reading.secondsSinceInput)
        let readUptime = reading.uptime - reading.secondsSinceInput
        defer { last = reading }
        guard let last, let lastActive, reading.at >= last.at, reading.uptime >= last.uptime else {
            // The first look, or a clock set back: start over from here.
            lastActive = reading.at
            (inputAt, inputUptime, wasAway) = (readAt, readUptime, reading.isAway)
            return nil
        }
        let slept = reading.at.timeIntervalSince(last.at) - (reading.uptime - last.uptime)
        if slept > 30 || reading.isAway { wasAway = true }
        // Input on a locked screen is not work yet.
        guard !reading.isAway,
              readAt.timeIntervalSince(inputAt) > Self.tolerance, readUptime - inputUptime > Self.tolerance
        else { return nil }

        let back = max(lastActive, readAt)
        let gap = DateInterval(start: lastActive, end: back)
        let isIdle = gap.duration >= TimeInterval(limitMinutes * 60) || (wasAway && gap.duration >= Self.minimumAway)
        self.lastActive = back
        (inputAt, inputUptime, wasAway) = (readAt, readUptime, false)
        return isIdle ? gap : nil
    }

    /// Whether nobody is at the Mac at the last look.
    public func isIdle(limitMinutes: Int) -> Bool {
        guard let last, let lastActive else { return false }
        return last.isAway || last.at.timeIntervalSince(lastActive) >= TimeInterval(limitMinutes * 60)
    }
}

/// The part of an idle period that falls in some other time.
public struct IdleSlice: Hashable, Sendable, Identifiable {
    public var period: IdlePeriod
    public var interval: DateInterval

    public var id: String { "\(period.id.rawValue)@\(interval.start.timeIntervalSince1970)" }
    public var minutes: Int { Int(interval.duration / 60) }
}

/// Arithmetic on stretches of time.
public enum IdleTime {
    /// Overlapping and touching intervals joined, in order.
    public static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
        intervals.sorted { $0.start < $1.start }.reduce(into: []) { result, next in
            if let last = result.last, next.start <= last.end {
                result[result.count - 1].end = max(last.end, next.end)
            } else {
                result.append(next)
            }
        }
    }

    public static func intersection(_ interval: DateInterval, with others: [DateInterval]) -> [DateInterval] {
        merged(others).compactMap { interval.intersection(with: $0) }.filter { $0.duration > 0 }
    }

    public static func subtracting(_ others: [DateInterval], from interval: DateInterval) -> [DateInterval] {
        var rest: [DateInterval] = []
        var cursor = interval.start
        for other in intersection(interval, with: others) {
            if other.start > cursor { rest.append(DateInterval(start: cursor, end: other.start)) }
            cursor = other.end
        }
        if cursor < interval.end { rest.append(DateInterval(start: cursor, end: interval.end)) }
        return rest
    }

    /// What to record of a gap: only time that counts (working hours or a
    /// running task), without meetings, one piece per day.
    public static func pieces(
        of gap: DateInterval, counted: [DateInterval], meetings: [DateInterval], limitMinutes: Int, calendar: Calendar
    ) -> [DateInterval] {
        // Crumbs beside a meeting or the end of the day say nothing.
        let shortest = min(TimeInterval(limitMinutes * 60), gap.duration)
        return intersection(gap, with: counted)
            .flatMap { subtracting(meetings, from: $0) }
            .filter { $0.duration >= shortest }
            .flatMap { splitAtMidnight($0, calendar: calendar) }
            .filter { $0.duration >= IdleTracker.minimumAway }
    }

    static func splitAtMidnight(_ interval: DateInterval, calendar: Calendar) -> [DateInterval] {
        var result: [DateInterval] = []
        var start = interval.start
        while start < interval.end {
            let midnight = calendar.date(from: calendar.epochDay(for: start).adding(days: 1))
            let end = min(interval.end, midnight)
            result.append(DateInterval(start: start, end: end))
            start = end
        }
        return result
    }

    /// The idle part of a task's sessions, oldest first.
    public static func slices(_ periods: [IdlePeriod], in sessions: [WorkSession], now: Date) -> [IdleSlice] {
        let worked = sessions.map { DateInterval(start: $0.startedAt, end: max($0.startedAt, $0.endedAt ?? now)) }
        return periods.sorted { $0.startedAt < $1.startedAt }.flatMap { period in
            intersection(period.interval, with: worked).map { IdleSlice(period: period, interval: $0) }
        }
    }

    public static func minutes(_ slices: [IdleSlice]) -> Int {
        Int(slices.reduce(0) { $0 + $1.interval.duration } / 60)
    }
}

/// How much time was idle, and what for.
public struct IdleSummary: Hashable, Sendable {
    public struct Reason: Hashable, Sendable, Identifiable {
        /// `nil` = no note yet.
        public var note: String?
        public var minutes: Int
        public var count: Int
        public var id: String { note ?? "" }
    }

    public var minutes: Int
    /// Most time first; what has no note comes last.
    public var reasons: [Reason]

    public init(_ periods: [IdlePeriod]) {
        minutes = periods.reduce(0) { $0 + $1.minutes }
        reasons = Dictionary(grouping: periods) { $0.note?.lowercased() ?? "" }.map { _, same in
            Reason(note: same[0].note, minutes: same.reduce(0) { $0 + $1.minutes }, count: same.count)
        }
        .sorted { ($0.note == nil ? 1 : 0, -$0.minutes, $0.id) < ($1.note == nil ? 1 : 0, -$1.minutes, $1.id) }
    }
}
