import Foundation
import XCTest
import ShiftTallyCore

final class ShiftTallyCoreTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_760_000_000)

    private func at(_ minutes: Double) -> Date {
        origin.addingTimeInterval(minutes * 60)
    }

    private func date(_ iso: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
    }

    func testClockActionsFreezeNetOnBreakAndCloseAnOpenBreak() throws {
        var ledger = Ledger()
        try ledger.clockIn(at: at(0))
        try ledger.startBreak(at: at(90))

        let active = try XCTUnwrap(ledger.activeShift)
        XCTAssertEqual(active.totals(through: at(120)).net, 90 * 60)
        XCTAssertEqual(active.totals(through: at(120)).unpaid, 30 * 60)

        try ledger.resume(at: at(125))
        XCTAssertEqual(ledger.activeShift?.totals(through: at(135)).net, 100 * 60)
        try ledger.startBreak(at: at(140))
        try ledger.clockOut(at: at(160))

        let completed = try XCTUnwrap(ledger.shifts.first)
        XCTAssertNil(ledger.activeShift)
        XCTAssertEqual(completed.end, at(160))
        XCTAssertEqual(completed.breaks.map(\.end), [at(125), at(160)])
        XCTAssertEqual(completed.totals(through: at(190)).net, 105 * 60)
        XCTAssertEqual(completed.totals(through: at(190)).unpaid, 55 * 60)
    }

    func testInvalidClockActionLeavesRunningStateIntact() throws {
        var ledger = Ledger()
        XCTAssertThrowsError(try ledger.resume(at: at(0)))
        try ledger.clockIn(at: at(10))
        try ledger.startBreak(at: at(15))
        let before = ledger

        XCTAssertThrowsError(try ledger.clockOut(at: at(14))) {
            XCTAssertEqual($0 as? LedgerError, .invalidBreakRange)
        }
        XCTAssertThrowsError(try ledger.clockIn(at: at(20))) {
            XCTAssertEqual($0 as? LedgerError, .activeShiftExists)
        }
        XCTAssertThrowsError(try ledger.startBreak(at: at(20))) {
            XCTAssertEqual($0 as? LedgerError, .alreadyOnBreak)
        }
        XCTAssertEqual(ledger, before)
    }

    func testSundayOvernightSplitsAtMondayInLocalTime() throws {
        let calendar = WorkCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        let start = try date("2026-12-06T22:00:00-05:00")
        let monday = try date("2026-12-07T00:00:00-05:00")
        let end = try date("2026-12-07T04:00:00-05:00")
        let pause = WorkBreak(
            start: try date("2026-12-06T23:30:00-05:00"),
            end: try date("2026-12-07T00:15:00-05:00")
        )
        let shift = Shift(start: start, end: end, breaks: [pause])
        let ledger = try Ledger(shifts: [shift])
        let days = calendar.split(shift, by: .day, through: end)
        let weeks = calendar.split(shift, by: .week, through: end)

        XCTAssertEqual(days.map(\.interval), weeks.map(\.interval))
        XCTAssertEqual(weeks.map(\.totals.unpaid), [30 * 60, 15 * 60])
        XCTAssertEqual(weeks.map(\.totals.net), [90 * 60, 225 * 60])
        XCTAssertEqual(weeks.last?.period.start, monday)

        let week = try XCTUnwrap(calendar.interval(for: .week, containing: monday))
        let summary = ledger.summary(in: week, through: end)
        XCTAssertEqual(summary.entries.first?.shift.id, shift.id)
        XCTAssertEqual(summary.totals.net, 225 * 60)
    }

    func testSpringForwardUsesElapsedSecondsAcrossSkippedHour() throws {
        let calendar = WorkCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let start = try date("2026-03-08T01:30:00-08:00")
        let end = try date("2026-03-08T04:30:00-07:00")
        let pause = WorkBreak(
            start: try date("2026-03-08T01:50:00-08:00"),
            end: try date("2026-03-08T03:20:00-07:00")
        )
        let shift = Shift(start: start, end: end, breaks: [pause])
        let day = try XCTUnwrap(calendar.interval(for: .day, containing: start))

        XCTAssertEqual(day.duration, 23 * 3600)
        XCTAssertEqual(shift.totals(through: end).elapsed, 2 * 3600)
        XCTAssertEqual(shift.totals(through: end).net, 90 * 60)
        XCTAssertNil(calendar.repeatedOccurrences(of: start))
    }

    func testFallBackDistinguishesTheTwoOccurrencesOfTheSameTime() throws {
        let calendar = WorkCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let start = try date("2026-11-01T00:30:00-07:00")
        let first = try date("2026-11-01T01:15:00-07:00")
        let second = try date("2026-11-01T01:15:00-08:00")
        let end = try date("2026-11-01T02:30:00-08:00")
        let shift = Shift(start: start, end: end, breaks: [WorkBreak(start: first, end: second)])
        let day = try XCTUnwrap(calendar.interval(for: .day, containing: start))
        let occurrences = try XCTUnwrap(calendar.repeatedOccurrences(of: second))

        XCTAssertEqual(day.duration, 25 * 3600)
        XCTAssertEqual(occurrences.start, first)
        XCTAssertEqual(occurrences.end, second)
        XCTAssertEqual(shift.totals(through: end).elapsed, 3 * 3600)
        XCTAssertEqual(shift.totals(through: end).net, 2 * 3600)
    }

    func testManualEditsAreAtomicAndAdjacentShiftsAreAllowed() throws {
        var ledger = Ledger()
        try ledger.addManualShift(start: at(0), end: at(120), now: at(300))
        try ledger.addManualShift(start: at(120), end: at(240), now: at(300))
        let first = try XCTUnwrap(ledger.shifts.first)
        let before = ledger

        XCTAssertThrowsError(try ledger.correctShift(
            id: first.id, start: at(0), end: at(121), breaks: [], now: at(300)
        )) {
            XCTAssertEqual($0 as? LedgerError, .overlappingShifts)
        }
        XCTAssertThrowsError(try ledger.correctShift(
            id: first.id, start: at(0), end: at(120),
            breaks: [.init(start: at(15), end: at(45)), .init(start: at(35), end: at(60))],
            now: at(300)
        )) {
            XCTAssertEqual($0 as? LedgerError, .overlappingBreaks)
        }
        XCTAssertThrowsError(try ledger.correctShift(
            id: first.id, start: at(0), end: at(120),
            breaks: [.init(start: at(110), end: at(130))], now: at(300)
        )) {
            XCTAssertEqual($0 as? LedgerError, .breakOutsideShift)
        }
        XCTAssertThrowsError(try ledger.addManualShift(
            start: at(240), end: at(301), now: at(300)
        )) {
            XCTAssertEqual($0 as? LedgerError, .futureTime)
        }
        XCTAssertThrowsError(try ledger.correctShift(
            id: first.id, start: at(120), end: at(120), breaks: [], now: at(300)
        )) {
            XCTAssertEqual($0 as? LedgerError, .invalidShiftRange)
        }
        XCTAssertEqual(ledger, before)

        try ledger.correctShift(
            id: first.id, start: at(5), end: at(120),
            breaks: [.init(start: at(55), end: at(65)), .init(start: at(20), end: at(35))],
            now: at(300)
        )
        XCTAssertEqual(ledger.shifts.first?.id, first.id)
        XCTAssertEqual(ledger.shifts.first?.breaks.map(\.start), [at(20), at(55)])
        XCTAssertEqual(ledger.shifts.first?.totals(through: at(300)).net, 90 * 60)
    }

    func testManualCorrectionCanFinishAnActiveShift() throws {
        var ledger = Ledger()
        try ledger.clockIn(at: at(10))
        try ledger.startBreak(at: at(60))
        let active = try XCTUnwrap(ledger.activeShift)
        let open = try XCTUnwrap(active.openBreak)

        XCTAssertThrowsError(try ledger.correctShift(
            id: active.id, start: at(5), end: at(100), breaks: active.breaks, now: at(120)
        )) {
            XCTAssertEqual($0 as? LedgerError, .openBreakInCompletedShift)
        }
        XCTAssertEqual(ledger.activeShift, active)
        try ledger.correctShift(
            id: active.id, start: at(5), end: at(100),
            breaks: [WorkBreak(id: open.id, start: at(60), end: at(80))], now: at(120)
        )
        XCTAssertNil(ledger.activeShift)
        XCTAssertEqual(ledger.shifts.first?.totals(through: at(120)).net, 75 * 60)
    }

    func testDailySummaryClipsAnOpenBreakAndCountsSeveralShifts() throws {
        let calendar = WorkCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let start = try date("2026-12-06T23:00:00Z")
        let firstEnd = try date("2026-12-07T01:00:00Z")
        let secondStart = try date("2026-12-07T02:00:00Z")
        let pauseStart = try date("2026-12-07T03:30:00Z")
        let now = try date("2026-12-07T04:00:00Z")
        var ledger = Ledger()
        try ledger.addManualShift(start: start, end: firstEnd, now: now)
        try ledger.clockIn(at: secondStart)
        try ledger.startBreak(at: pauseStart)
        let day = try XCTUnwrap(calendar.interval(for: .day, containing: now))
        let summary = ledger.summary(in: day, through: now)

        XCTAssertEqual(summary.entries.count, 2)
        XCTAssertEqual(summary.totals.elapsed, 3 * 3600)
        XCTAssertEqual(summary.totals.unpaid, 30 * 60)
        XCTAssertEqual(summary.totals.net, 150 * 60)
    }

    func testLocalFileRoundTripsOpenBreakAndRefusesUnreadableData() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        let file = LedgerFile(url: url)

        XCTAssertEqual(try file.load(), Ledger())
        var ledger = Ledger()
        try ledger.clockIn(at: at(0))
        try ledger.startBreak(at: at(60))
        try file.save(ledger)
        XCTAssertEqual(try file.load(), ledger)

        let corrupt = Data("broken".utf8)
        try corrupt.write(to: url, options: .atomic)
        XCTAssertThrowsError(try file.load())
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testOpenShiftCannotBeOverlappedByAManualEntry() throws {
        var ledger = Ledger()
        try ledger.clockIn(at: at(30))
        let before = ledger

        XCTAssertThrowsError(try ledger.addManualShift(start: at(20), end: at(40), now: at(60))) {
            XCTAssertEqual($0 as? LedgerError, .overlappingShifts)
        }
        XCTAssertEqual(ledger, before)
        try ledger.addManualShift(start: at(20), end: at(30), now: at(60))
        XCTAssertEqual(ledger.shifts.count, 2)
        XCTAssertEqual(ledger.activeShift, before.activeShift)
    }
}
