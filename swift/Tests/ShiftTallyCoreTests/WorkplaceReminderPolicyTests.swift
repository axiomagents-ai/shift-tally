import Foundation
import XCTest
@testable import ShiftTallyCore

final class WorkplaceReminderPolicyTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let monday = WorkplaceReminderPolicy.Schedule(
        arrivalMinutes: [.monday: 540], minutesEarly: 30, minutesLate: 45
    )

    func testWrongWeekdayAndFarOutsideWindowHaveNoCandidate() {
        var state = WorkplaceReminderPolicy.State()
        for value in ["2026-12-06T09:00:00Z", "2026-12-07T08:29:59Z", "2026-12-07T09:43:00Z", "2026-12-07T18:00:00Z"] {
            XCTAssertNil(state.offer(at: date(value), id: UUID(), schedule: monday, zone: utc, hasActiveShift: false))
        }
        XCTAssertNil(state.suppressUntil)
    }

    func testActiveShiftPreventsArrivalReminder() {
        var state = WorkplaceReminderPolicy.State()
        let now = date("2026-12-07T09:00:00Z")
        XCTAssertNil(state.offer(at: now, id: UUID(), schedule: monday, zone: utc, hasActiveShift: true))
        XCTAssertNil(state.candidate)
    }

    func testDwellAndExpiryAreHalfOpen() throws {
        var state = WorkplaceReminderPolicy.State()
        let now = date("2026-12-07T08:30:00Z")
        let candidate = try XCTUnwrap(state.offer(at: now, id: UUID(), schedule: monday, zone: utc, hasActiveShift: false))
        XCTAssertEqual(candidate.deliverAt, date("2026-12-07T08:32:00Z"))
        XCTAssertEqual(candidate.expiresAt, date("2026-12-07T08:42:00Z"))
        XCTAssertFalse(candidate.isReviewable(at: candidate.deliverAt.addingTimeInterval(-1)))
        XCTAssertTrue(candidate.isReviewable(at: candidate.deliverAt))
        XCTAssertTrue(candidate.isReviewable(at: candidate.expiresAt.addingTimeInterval(-1)))
        XCTAssertFalse(candidate.isReviewable(at: candidate.expiresAt))
        state.prune(at: candidate.expiresAt)
        XCTAssertNil(state.candidate)
        XCTAssertEqual(state.suppressUntil, date("2026-12-07T12:32:00Z"))
    }

    func testExpiryIsClippedToTheEndOfTheArrivalWindow() throws {
        var state = WorkplaceReminderPolicy.State()
        let candidate = try XCTUnwrap(state.offer(
            at: date("2026-12-07T09:41:00Z"), id: UUID(), schedule: monday, zone: utc, hasActiveShift: false
        ))
        XCTAssertEqual(candidate.deliverAt, date("2026-12-07T09:43:00Z"))
        XCTAssertEqual(candidate.expiresAt, date("2026-12-07T09:45:00Z"))
    }

    func testExitAndCancelWithdrawAndThrottleDuplicatesAcrossRelaunch() throws {
        var state = WorkplaceReminderPolicy.State()
        let id = UUID()
        let now = date("2026-12-07T09:00:00Z")
        XCTAssertNotNil(state.offer(at: now, id: id, schedule: monday, zone: utc, hasActiveShift: false))
        XCTAssertNil(state.offer(at: now, id: UUID(), schedule: monday, zone: utc, hasActiveShift: false))
        XCTAssertNil(state.withdraw(id: UUID()))
        XCTAssertEqual(state.candidate?.id, id)
        XCTAssertEqual(state.withdraw(id: id)?.id, id)
        XCTAssertNil(state.candidate)
        XCTAssertNil(state.withdraw(id: id))

        let data = try JSONEncoder().encode(state)
        var reopened = try JSONDecoder().decode(WorkplaceReminderPolicy.State.self, from: data)
        XCTAssertNil(reopened.offer(at: now.addingTimeInterval(60), id: UUID(), schedule: monday, zone: utc, hasActiveShift: false))
        let nextMonday = date("2026-12-14T09:00:00Z")
        let nextID = UUID()
        XCTAssertNotNil(reopened.offer(at: nextMonday, id: nextID, schedule: monday, zone: utc, hasActiveShift: false))
        XCTAssertNil(reopened.withdraw(id: id))
        XCTAssertEqual(reopened.withdraw()?.id, nextID)
    }

    func testEarlyAndLateWindowsCanCrossMidnight() throws {
        let early = WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.tuesday: 10], minutesEarly: 30, minutesLate: 15)
        let mondayNight = date("2026-12-07T23:45:00Z")
        let earlyWindow = try XCTUnwrap(early.window(containing: mondayNight, through: mondayNight, in: utc))
        XCTAssertEqual(earlyWindow.start, date("2026-12-07T23:40:00Z"))
        XCTAssertEqual(earlyWindow.end, date("2026-12-08T00:25:00Z"))

        let late = WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.monday: 23 * 60 + 50], minutesEarly: 15, minutesLate: 30)
        let tuesdayMorning = date("2026-12-08T00:05:00Z")
        let lateWindow = try XCTUnwrap(late.window(containing: tuesdayMorning, through: tuesdayMorning, in: utc))
        XCTAssertEqual(lateWindow.start, date("2026-12-07T23:35:00Z"))
        XCTAssertEqual(lateWindow.end, date("2026-12-08T00:20:00Z"))
    }

    func testWorkplaceZoneAndDaylightSavingTransitions() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let spring = WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.sunday: 150], minutesEarly: 0, minutesLate: 20)
        let springArrival = date("2026-03-08T07:05:00Z")
        let springWindow = try XCTUnwrap(spring.window(containing: springArrival, through: springArrival, in: newYork))
        XCTAssertEqual(springWindow.start, date("2026-03-08T07:00:00Z"))

        let fall = WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.sunday: 90], minutesEarly: 0, minutesLate: 20)
        let first = date("2026-11-01T05:35:00Z")
        let second = date("2026-11-01T06:35:00Z")
        XCTAssertNotNil(fall.window(containing: first, through: first, in: newYork))
        XCTAssertNil(fall.window(containing: second, through: second, in: newYork))
    }

    func testInvalidScheduleCannotOffer() {
        for schedule in [
            WorkplaceReminderPolicy.Schedule(arrivalMinutes: [:], minutesEarly: 30, minutesLate: 45),
            WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.monday: 1440], minutesEarly: 30, minutesLate: 45),
            WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.monday: 540], minutesEarly: 30, minutesLate: 0)
        ] {
            var state = WorkplaceReminderPolicy.State()
            XCTAssertFalse(schedule.isValid)
            XCTAssertNil(state.offer(
                at: date("2026-12-07T09:00:00Z"), id: UUID(), schedule: schedule, zone: utc, hasActiveShift: false
            ))
        }
    }

    func testOptOutTombstoneRejectsBoundaryThatSurvivedDeletion() throws {
        let existingBoundary = UUID()
        let active = WorkplaceReminderPolicy.Consent.granted(existingBoundary)
        let activeAfterRelaunch = try XCTUnwrap(WorkplaceReminderPolicy.Consent(storedValue: active.storedValue))
        XCTAssertTrue(activeAfterRelaunch.permits(existingBoundary))

        let revokedAfterRelaunch = try XCTUnwrap(
            WorkplaceReminderPolicy.Consent(storedValue: WorkplaceReminderPolicy.Consent.off.storedValue)
        )
        XCTAssertEqual(revokedAfterRelaunch, .off)
        XCTAssertFalse(revokedAfterRelaunch.permits(existingBoundary))
        XCTAssertFalse(activeAfterRelaunch.permits(UUID()))
    }

    func testMissingOrLegacyGrantCannotAuthorizeSavedWorkplace() {
        let legacy = Data("true".utf8)
        let invalid = Data("v1:on:invalid-id".utf8)
        let otherVersion = Data("v2:on:\(UUID().uuidString)".utf8)
        let grantData: [Data?] = [nil, legacy, invalid, otherVersion]
        for data in grantData {
            let grant = data.flatMap { WorkplaceReminderPolicy.Consent(storedValue: $0) }
            XCTAssertNil(grant)
            XCTAssertNotEqual(grant?.permits(UUID()), true)
        }
    }

    func testColdStartUsesReceiptTimeAndRevalidatesExistingCandidate() throws {
        let receipt = date("2026-12-07T08:30:00Z")
        let resolved = receipt.addingTimeInterval(5)
        XCTAssertTrue(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: receipt, now: resolved))
        XCTAssertFalse(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: receipt, now: receipt.addingTimeInterval(16)))
        XCTAssertFalse(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: receipt, now: receipt.addingTimeInterval(-1)))

        var state = WorkplaceReminderPolicy.State()
        _ = state.offer(at: receipt, id: UUID(), schedule: monday, zone: utc, hasActiveShift: false)
        let saved = try JSONEncoder().encode(state)
        let reopened = try JSONDecoder().decode(WorkplaceReminderPolicy.State.self, from: saved)
        let candidate = try XCTUnwrap(reopened.candidate)
        XCTAssertEqual(candidate.deliverAt, receipt.addingTimeInterval(120))
        XCTAssertTrue(candidate.isCurrent(at: resolved, schedule: monday, zone: utc))
        XCTAssertFalse(candidate.isCurrent(at: candidate.expiresAt, schedule: monday, zone: utc))
        let moved = WorkplaceReminderPolicy.Schedule(arrivalMinutes: [.monday: 600], minutesEarly: 30, minutesLate: 45)
        XCTAssertFalse(candidate.isCurrent(at: resolved, schedule: moved, zone: utc))
    }

    func testColdDefaultTapNeedsFreshReceiptAndUnexpiredCandidate() throws {
        var state = WorkplaceReminderPolicy.State()
        let arrival = date("2026-12-07T09:41:00Z")
        let candidate = try XCTUnwrap(
            state.offer(at: arrival, id: UUID(), schedule: monday, zone: utc, hasActiveShift: false)
        )
        let opened = date("2026-12-07T09:44:50Z")
        let sceneReady = opened.addingTimeInterval(5)
        XCTAssertTrue(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: opened, now: sceneReady))
        XCTAssertTrue(candidate.isReviewable(at: sceneReady))
        XCTAssertTrue(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: opened, now: candidate.expiresAt))
        XCTAssertFalse(candidate.isReviewable(at: candidate.expiresAt))
        XCTAssertFalse(WorkplaceReminderPolicy.isFreshDeferredEvent(receivedAt: opened, now: opened.addingTimeInterval(16)))
    }

    func testColdBackgroundCandidateRequiresVerifiedAlertsForInlinePresentation() {
        // Pending and denied both supply false until the system confirms alert access.
        for verification in [false, true, false] {
            XCTAssertEqual(WorkplaceReminderPolicy.permitsForegroundPresentation(
                backgroundCandidate: true, backgroundAlertsAllowed: verification
            ), verification)
            XCTAssertTrue(WorkplaceReminderPolicy.permitsForegroundPresentation(
                backgroundCandidate: false, backgroundAlertsAllowed: verification
            ))
            XCTAssertFalse(WorkplaceReminderPolicy.permitsForegroundPresentation(
                backgroundCandidate: nil, backgroundAlertsAllowed: verification
            ))
        }
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }
}
