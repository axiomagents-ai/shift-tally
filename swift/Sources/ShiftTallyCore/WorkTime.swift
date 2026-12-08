import Foundation

public enum WorkPeriod: Equatable {
    case day
    case week
}

public struct WorkCalendar {
    public let calendar: Calendar

    public init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        self.calendar = calendar
    }

    public func interval(for period: WorkPeriod, containing date: Date) -> DateInterval? {
        calendar.dateInterval(of: period == .day ? .day : .weekOfYear, for: date)
    }

    public func repeatedOccurrences(of date: Date) -> DateInterval? {
        guard let day = interval(for: .day, containing: date) else { return nil }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let beforeDay = day.start.addingTimeInterval(-1)
        guard let first = calendar.nextDate(
            after: beforeDay, matching: parts, matchingPolicy: .strict, repeatedTimePolicy: .first
        ), let last = calendar.nextDate(
            after: beforeDay, matching: parts, matchingPolicy: .strict, repeatedTimePolicy: .last
        ), day.start <= first, first < last, last < day.end else { return nil }

        let exactSeconds = date.timeIntervalSinceReferenceDate
        let fraction = exactSeconds - exactSeconds.rounded(.down)
        return DateInterval(start: first.addingTimeInterval(fraction), end: last.addingTimeInterval(fraction))
    }

    public func split(_ shift: Shift, by period: WorkPeriod, through now: Date) -> [ShiftSlice] {
        let end = shift.end ?? now
        var cursor = shift.start
        var slices: [ShiftSlice] = []

        while cursor < end,
              let bucket = interval(for: period, containing: cursor),
              let slice = shift.slice(in: bucket, through: now) {
            slices.append(slice)
            cursor = slice.interval.end
        }
        return slices
    }
}

public struct WorkTotals: Equatable {
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var unpaid: TimeInterval = 0

    public var net: TimeInterval { max(0, elapsed - unpaid) }

    fileprivate mutating func add(_ other: WorkTotals) {
        elapsed += other.elapsed
        unpaid += other.unpaid
    }

    fileprivate init(elapsed: TimeInterval = 0, unpaid: TimeInterval = 0) {
        self.elapsed = elapsed
        self.unpaid = unpaid
    }
}

public struct ShiftSlice: Equatable {
    public let shift: Shift
    public let period: DateInterval
    public let interval: DateInterval
    public let totals: WorkTotals
}

public struct WorkSummary {
    public let entries: [ShiftSlice]
    public let totals: WorkTotals
}

public extension Ledger {
    func summary(in period: DateInterval, through now: Date) -> WorkSummary {
        let entries = shifts.compactMap { $0.slice(in: period, through: now) }
        var totals = WorkTotals()
        for entry in entries { totals.add(entry.totals) }
        return WorkSummary(entries: entries, totals: totals)
    }
}

public extension Shift {
    func totals(through now: Date) -> WorkTotals {
        totals(from: start, to: end ?? now, through: now)
    }

    fileprivate func slice(in period: DateInterval, through now: Date) -> ShiftSlice? {
        let clippedStart = max(start, period.start)
        let clippedEnd = min(end ?? now, period.end)
        guard clippedStart < clippedEnd else { return nil }
        return ShiftSlice(
            shift: self,
            period: period,
            interval: DateInterval(start: clippedStart, end: clippedEnd),
            totals: totals(from: clippedStart, to: clippedEnd, through: now)
        )
    }

    private func totals(from lower: Date, to upper: Date, through now: Date) -> WorkTotals {
        guard lower < upper else { return WorkTotals() }
        let elapsed = upper.timeIntervalSince(lower)
        let unpaid = breaks.reduce(0.0) { sum, pause in
            let start = max(lower, pause.start)
            let end = min(upper, pause.end ?? now)
            return sum + max(0, end.timeIntervalSince(start))
        }
        return WorkTotals(elapsed: elapsed, unpaid: unpaid)
    }
}
