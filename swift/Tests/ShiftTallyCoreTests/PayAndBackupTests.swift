import Foundation
import XCTest
import ShiftTallyCore

final class PayAndBackupTests: XCTestCase {
    private func date(_ iso: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
    }

    private func calendar(_ identifier: String = "UTC") throws -> WorkCalendar {
        WorkCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: identifier)))
    }

    func testMondayDefaultAndCustomWeeklyAnchor() throws {
        let work = try calendar()
        let sunday = try date("2026-12-06T22:00:00Z")
        let monday = try date("2026-12-07T00:00:00Z")
        XCTAssertEqual(work.payPeriod(containing: sunday, settings: PaySettings())?.end, monday)
        XCTAssertEqual(work.payPeriod(containing: monday, settings: PaySettings())?.start, monday)

        let settings = PaySettings(anchor: CalendarDay(containing: sunday, in: work.calendar))
        XCTAssertEqual(work.payPeriod(containing: monday, settings: settings)?.start,
                       try date("2026-12-06T00:00:00Z"))
    }

    func testBiweeklyAnchorWorksBeforeAnchorAndAcrossSpringForward() throws {
        let work = try calendar("America/New_York")
        let anchor = try date("2026-03-09T15:00:00-04:00")
        let settings = PaySettings(cycle: .biweekly, anchor: CalendarDay(containing: anchor, in: work.calendar))
        let sunday = try date("2026-03-08T22:00:00-04:00")
        let prior = try XCTUnwrap(work.payPeriod(containing: sunday, settings: settings))
        let boundary = try date("2026-03-09T00:00:00-04:00")

        XCTAssertEqual(prior.start, try date("2026-02-23T00:00:00-05:00"))
        XCTAssertEqual(prior.end, boundary)
        XCTAssertEqual(prior.duration, (14 * 24 - 1) * 3600)
        XCTAssertEqual(work.payPeriod(containing: boundary, settings: settings)?.start, prior.end)
    }

    func testMonthlyPeriodsAndOvernightBreakAllocation() throws {
        let work = try calendar()
        let start = try date("2026-11-30T22:00:00Z")
        let end = try date("2026-12-01T06:00:00Z")
        let pause = WorkBreak(start: try date("2026-11-30T23:45:00Z"), end: try date("2026-12-01T00:15:00Z"))
        let ledger = try Ledger(shifts: [Shift(start: start, end: end, breaks: [pause])])
        let settings = PaySettings(cycle: .monthly)
        let first = try XCTUnwrap(work.payPeriod(containing: start, settings: settings))
        let second = try XCTUnwrap(work.payPeriod(containing: end, settings: settings))

        XCTAssertEqual(first.end, second.start)
        XCTAssertEqual(ledger.summary(in: first, through: end).totals.net, 105 * 60)
        XCTAssertEqual(ledger.summary(in: second, through: end).totals.net, 345 * 60)
    }

    func testGrossUsesHalfUpOnTheWholePeriodInMinorUnits() throws {
        let rate = try HourlyRate(amount: Decimal(1001) / 100, currencyCode: "USD")
        let halfHour = try XCTUnwrap(rate.estimatedMinorUnits(netSeconds: 1800))
        XCTAssertEqual(rate.minorUnitsPerHour, 1001)
        XCTAssertEqual(halfHour, 501)
        XCTAssertEqual(rate.majorUnits(for: halfHour), Decimal(501) / 100)
        XCTAssertEqual(rate.estimatedMinorUnits(netSeconds: 3600), 1001)

        let canadian = try HourlyRate(amount: Decimal(1001) / 100, currencyCode: "CAD")
        XCTAssertEqual(canadian.estimatedMinorUnits(netSeconds: 1800), 501)
        let secondTie = try HourlyRate(amount: Decimal(1003) / 100, currencyCode: "USD")
        XCTAssertEqual(secondTie.estimatedMinorUnits(netSeconds: 1800), 502)
        let overnightRate = try HourlyRate(amount: Decimal(1999) / 100, currencyCode: "USD")
        XCTAssertEqual(overnightRate.estimatedMinorUnits(netSeconds: 105 * 60), 3498)
        XCTAssertEqual(overnightRate.estimatedMinorUnits(netSeconds: 345 * 60), 11494)
        XCTAssertEqual(overnightRate.estimatedMinorUnits(netSeconds: 450 * 60), 14993)
        XCTAssertThrowsError(try HourlyRate(amount: Decimal(-1), currencyCode: "USD"))
        XCTAssertThrowsError(try HourlyRate(amount: Decimal(10001) / 1000, currencyCode: "USD"))
        XCTAssertThrowsError(try HourlyRate(amount: Decimal(1), currencyCode: "ZZZ"))

        let yen = try HourlyRate(amount: 101, currencyCode: "JPY")
        XCTAssertEqual(yen.estimatedMinorUnits(netSeconds: 1800), 51)
        let dinar = try HourlyRate(amount: Decimal(1001) / 1000, currencyCode: "KWD")
        XCTAssertEqual(dinar.estimatedMinorUnits(netSeconds: 1800), 501)
    }

    func testCSVReportsClippedTimeAndTheSameRoundedGrossAsDisplay() throws {
        let work = try calendar()
        let start = try date("2026-12-07T09:00:00Z")
        let end = try date("2026-12-07T09:45:00Z")
        let pause = WorkBreak(start: try date("2026-12-07T09:15:00Z"), end: try date("2026-12-07T09:30:00Z"))
        let ledger = try Ledger(shifts: [Shift(start: start, end: end, breaks: [pause])])
        let period = try XCTUnwrap(work.payPeriod(containing: end, settings: PaySettings()))
        let rate = try HourlyRate(amount: Decimal(1001) / 100, currencyCode: "USD")
        let data = PeriodCSV.render(ledger: ledger, period: period, through: end, rate: rate)
        let rows = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
            .filter { !$0.isEmpty }.map { $0.components(separatedBy: ",") }

        XCTAssertEqual(rows.count, 3)
        guard rows.count == 3, rows.allSatisfy({ $0.count == 17 }) else {
            return XCTFail("Malformed CSV rows")
        }
        XCTAssertEqual(rows[1][0], "period_total")
        XCTAssertEqual(Array(rows[1][9...11]), ["2700.000000", "900.000000", "1800.000000"])
        XCTAssertEqual(Array(rows[1].suffix(4)), ["USD", "2", "1001", "501"])
        XCTAssertEqual(rows[2][0], "shift")
        XCTAssertEqual(rows[2][12], "false")
    }

    func testLegacyBackupMigratesExactRecordsAndVersionTwoPreservesSettings() throws {
        struct Legacy: Encodable {
            let version = 1
            let shifts: [Shift]
        }
        let start = try date("2026-12-07T09:00:00Z").addingTimeInterval(0.125)
        let shift = Shift(start: start, end: nil, breaks: [
            WorkBreak(start: start.addingTimeInterval(7200), end: nil)
        ])
        let bytes = try JSONEncoder().encode(Legacy(shifts: [shift]))
        var restored = try LedgerFile.decode(bytes)
        XCTAssertEqual(restored.ledger.activeShift, shift)
        XCTAssertEqual(restored.settings, PaySettings())

        restored.settings.cycle = .biweekly
        restored.settings.hourlyRate = try HourlyRate(amount: 21, currencyCode: "CHF")
        XCTAssertEqual(try LedgerFile.decode(LedgerFile.encode(restored)), restored)
        XCTAssertThrowsError(try LedgerFile.decode(JSONEncoder().encode(Legacy(shifts: [shift, shift]))))
        XCTAssertThrowsError(try LedgerFile.decode(Data(#"{"version":99,"shifts":[]}"#.utf8)))
        XCTAssertThrowsError(try LedgerFile.decode(Data(#"{"version":2,"shifts":[]}"#.utf8)))
    }

    func testRemovingCompletedShiftPreservesOtherRecordsAndProtectsRunningShift() throws {
        let start = try date("2026-12-07T09:00:00Z")
        let end = try date("2026-12-07T17:00:00Z")
        let completed = Shift(start: start, end: end)
        let active = Shift(start: end, end: nil)
        var ledger = try Ledger(shifts: [completed, active])

        XCTAssertThrowsError(try ledger.removeCompletedShift(id: active.id)) {
            XCTAssertEqual($0 as? LedgerError, .activeShiftCannotBeRemoved)
        }
        XCTAssertEqual(ledger.shifts, [completed, active])
        try ledger.removeCompletedShift(id: completed.id)
        XCTAssertEqual(ledger.shifts, [active])
    }

    func testBackupRestoreRejectsFutureShiftsAndBreaksWithoutChangingLoadSemantics() throws {
        let now = try date("2026-12-07T17:00:00Z")
        let past = now.addingTimeInterval(-3600)
        let future = now.addingTimeInterval(60)
        let cases = [
            Shift(start: future, end: nil),
            Shift(start: past, end: future),
            Shift(start: past, end: nil, breaks: [WorkBreak(start: past, end: future)]),
            Shift(start: past, end: nil, breaks: [WorkBreak(start: future, end: nil)])
        ]
        for shift in cases {
            let data = try ShiftTallyData(ledger: Ledger(shifts: [shift]))
            let bytes = try LedgerFile.encode(data)
            XCTAssertEqual(try LedgerFile.decode(bytes), data)
            XCTAssertThrowsError(try LedgerFile.decodeBackup(bytes, now: now)) {
                XCTAssertEqual($0 as? LedgerError, .futureTime)
            }
        }
    }

    func testBackupRestoreAllowsPastActiveShiftWithOpenBreakAndPaySettings() throws {
        let now = try date("2026-12-07T17:00:00Z")
        let start = now.addingTimeInterval(-3600)
        let shift = Shift(start: start, end: nil, breaks: [WorkBreak(start: now, end: nil)])
        let rate = try HourlyRate(amount: Decimal(1001) / 100, currencyCode: "CAD")
        let original = try ShiftTallyData(
            ledger: Ledger(shifts: [shift]), settings: PaySettings(cycle: .biweekly, hourlyRate: rate)
        )
        let restored = try LedgerFile.decodeBackup(LedgerFile.encode(original), now: now)
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.ledger.activeShift, shift)
    }
}
