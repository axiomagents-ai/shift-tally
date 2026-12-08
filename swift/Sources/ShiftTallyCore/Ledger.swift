import Foundation

public struct WorkBreak: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let start: Date
    public let end: Date?

    public init(id: UUID = UUID(), start: Date, end: Date?) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public struct Shift: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let start: Date
    public let end: Date?
    public let breaks: [WorkBreak]

    public init(id: UUID = UUID(), start: Date, end: Date?, breaks: [WorkBreak] = []) {
        self.id = id
        self.start = start
        self.end = end
        self.breaks = breaks
    }

    public var openBreak: WorkBreak? {
        breaks.last.flatMap { $0.end == nil ? $0 : nil }
    }
}

public enum LedgerError: LocalizedError, Equatable {
    case invalidTime, futureTime, invalidShiftRange, invalidBreakRange
    case breakOutsideShift, overlappingBreaks, openBreakInCompletedShift
    case overlappingShifts, duplicateShift, duplicateBreak, shiftNotFound
    case activeShiftExists, noActiveShift, alreadyOnBreak, notOnBreak
    case completedShiftRequiresEnd, activeShiftCannotBeRemoved

    public var errorDescription: String? {
        switch self {
        case .invalidTime: return "Choose a valid date and time."
        case .futureTime: return "Shift and break times must be at or before the current time."
        case .invalidShiftRange: return "Clock-out must be after clock-in."
        case .invalidBreakRange: return "The break end must be after its start."
        case .breakOutsideShift: return "Keep each break within the shift’s start and end."
        case .overlappingBreaks: return "Break times overlap. Adjust the start or end of one break."
        case .openBreakInCompletedShift: return "Set an end time for each break before completing the shift."
        case .overlappingShifts: return "This time overlaps another shift. Check the dates and times in Pay Period."
        case .duplicateShift: return "A shift with this identifier already exists."
        case .duplicateBreak: return "A break appears more than once in this shift."
        case .shiftNotFound: return "This shift is unavailable. Open Pay Period and choose the shift again."
        case .activeShiftExists: return "A shift is already running."
        case .noActiveShift: return "Clock in to start a shift."
        case .alreadyOnBreak: return "A break is already running."
        case .notOnBreak: return "There’s no running break to resume from."
        case .completedShiftRequiresEnd: return "A completed shift needs a clock-out time."
        case .activeShiftCannotBeRemoved: return "Clock out or set a clock-out time before removing this shift."
        }
    }
}

public struct Ledger: Equatable, Sendable {
    public private(set) var shifts: [Shift]

    public init() {
        shifts = []
    }

    public init(shifts: [Shift]) throws {
        let ordered = try shifts.map(Self.validatedShift).sorted { $0.start < $1.start }
        guard Set(ordered.map(\.id)).count == ordered.count else {
            throw LedgerError.duplicateShift
        }

        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            guard let end = earlier.end, end <= later.start else {
                throw LedgerError.overlappingShifts
            }
        }

        self.shifts = ordered
    }

    public var activeShift: Shift? {
        shifts.last.flatMap { $0.end == nil ? $0 : nil }
    }

    public mutating func clockIn(at now: Date) throws {
        guard activeShift == nil else { throw LedgerError.activeShiftExists }
        try save(Shift(start: now, end: nil), at: now)
    }

    public mutating func startBreak(at now: Date) throws {
        guard let shift = activeShift else { throw LedgerError.noActiveShift }
        guard shift.openBreak == nil else { throw LedgerError.alreadyOnBreak }
        let breaks = shift.breaks + [WorkBreak(start: now, end: nil)]
        try save(Shift(id: shift.id, start: shift.start, end: nil, breaks: breaks), at: now)
    }

    public mutating func resume(at now: Date) throws {
        guard let shift = activeShift else { throw LedgerError.noActiveShift }
        guard shift.openBreak != nil else { throw LedgerError.notOnBreak }
        try save(Shift(id: shift.id, start: shift.start, end: nil, breaks: endingBreak(in: shift, at: now)), at: now)
    }

    public mutating func clockOut(at now: Date) throws {
        guard let shift = activeShift else { throw LedgerError.noActiveShift }
        try save(Shift(id: shift.id, start: shift.start, end: now, breaks: endingBreak(in: shift, at: now)), at: now)
    }

    public mutating func addManualShift(
        start: Date, end: Date, breaks: [WorkBreak] = [], now: Date
    ) throws {
        try save(Shift(start: start, end: end, breaks: breaks), at: now)
    }

    public mutating func correctShift(
        id: UUID, start: Date, end: Date?, breaks: [WorkBreak], now: Date
    ) throws {
        guard let original = shifts.first(where: { $0.id == id }) else {
            throw LedgerError.shiftNotFound
        }
        if original.end != nil, end == nil { throw LedgerError.completedShiftRequiresEnd }
        try save(Shift(id: id, start: start, end: end, breaks: breaks), at: now)
    }

    public mutating func removeCompletedShift(id: UUID) throws {
        guard let index = shifts.firstIndex(where: { $0.id == id }) else { throw LedgerError.shiftNotFound }
        guard shifts[index].end != nil else { throw LedgerError.activeShiftCannotBeRemoved }
        shifts.remove(at: index)
    }

    public func validateForRestore(at now: Date) throws {
        guard now.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }
        for shift in shifts {
            try Self.requireNoFutureTimes(shift, now: now)
        }
    }

    private func endingBreak(in shift: Shift, at end: Date) -> [WorkBreak] {
        guard let openBreak = shift.openBreak else { return shift.breaks }
        return Array(shift.breaks.dropLast()) + [WorkBreak(id: openBreak.id, start: openBreak.start, end: end)]
    }

    private mutating func save(_ shift: Shift, at now: Date) throws {
        guard now.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }

        var proposed = shifts
        if let index = proposed.firstIndex(where: { $0.id == shift.id }) {
            proposed[index] = shift
        } else {
            proposed.append(shift)
        }
        let validated = try Ledger(shifts: proposed)
        try Self.requireNoFutureTimes(shift, now: now)
        self = validated
    }

    private static func requireNoFutureTimes(_ shift: Shift, now: Date) throws {
        guard shift.start <= now, (shift.end ?? shift.start) <= now,
              shift.breaks.allSatisfy({ $0.start <= now && ($0.end ?? $0.start) <= now }) else {
            throw LedgerError.futureTime
        }
    }

    private static func validatedShift(_ shift: Shift) throws -> Shift {
        guard shift.start.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }
        if let end = shift.end {
            guard end.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }
            guard shift.start < end else { throw LedgerError.invalidShiftRange }
        }

        guard Set(shift.breaks.map(\.id)).count == shift.breaks.count else {
            throw LedgerError.duplicateBreak
        }
        for pause in shift.breaks {
            guard pause.start.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }
            if let end = pause.end {
                guard end.timeIntervalSinceReferenceDate.isFinite else { throw LedgerError.invalidTime }
                guard pause.start < end else { throw LedgerError.invalidBreakRange }
            }
            guard shift.start <= pause.start else { throw LedgerError.breakOutsideShift }
            if let shiftEnd = shift.end {
                guard let end = pause.end else { throw LedgerError.openBreakInCompletedShift }
                guard end <= shiftEnd else { throw LedgerError.breakOutsideShift }
            }
        }

        let breaks = shift.breaks.sorted { $0.start < $1.start }
        for (earlier, later) in zip(breaks, breaks.dropFirst()) {
            guard let end = earlier.end, end <= later.start else {
                throw LedgerError.overlappingBreaks
            }
        }
        return Shift(id: shift.id, start: shift.start, end: shift.end, breaks: breaks)
    }
}
