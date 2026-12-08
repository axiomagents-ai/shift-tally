import Foundation

public enum WorkplaceReminderPolicy {
    public static let dwell: TimeInterval = 120
    public static let lifetime: TimeInterval = 10 * 60
    public static let cooldown: TimeInterval = 4 * 60 * 60
    public static let deferredEventLifetime: TimeInterval = 15

    public static func isFreshDeferredEvent(receivedAt: Date, now: Date) -> Bool {
        (0...deferredEventLifetime).contains(now.timeIntervalSince(receivedAt))
    }

    public static func permitsForegroundPresentation(
        backgroundCandidate: Bool?, backgroundAlertsAllowed: Bool
    ) -> Bool {
        guard let backgroundCandidate else { return false }
        return !backgroundCandidate || backgroundAlertsAllowed
    }

    public enum Consent: Equatable {
        case off
        case granted(UUID)

        public init?(storedValue: Data) {
            guard let text = String(data: storedValue, encoding: .utf8) else { return nil }
            if text == "v1:off" {
                self = .off
            } else if text.hasPrefix("v1:on:"),
                      let id = UUID(uuidString: String(text.dropFirst("v1:on:".count))) {
                self = .granted(id)
            } else {
                return nil
            }
        }

        public var storedValue: Data {
            switch self {
            case .off: return Data("v1:off".utf8)
            case .granted(let id): return Data(("v1:on:" + id.uuidString).utf8)
            }
        }

        public func permits(_ boundaryID: UUID) -> Bool {
            self == .granted(boundaryID)
        }
    }

    public enum Weekday: Int, CaseIterable, Codable, Hashable {
        case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

        public static let mondayFirst: [Self] = [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
    }

    public struct Schedule: Codable, Equatable {
        public var arrivalMinutes: [Weekday: Int]
        public var minutesEarly: Int
        public var minutesLate: Int

        public init(arrivalMinutes: [Weekday: Int], minutesEarly: Int, minutesLate: Int) {
            self.arrivalMinutes = arrivalMinutes
            self.minutesEarly = minutesEarly
            self.minutesLate = minutesLate
        }

        public var isValid: Bool {
            !arrivalMinutes.isEmpty
                && arrivalMinutes.values.allSatisfy { (0..<1440).contains($0) }
                && (0...120).contains(minutesEarly)
                && (5...120).contains(minutesLate)
        }

        // Today's window and its neighbors can overlap. Prefer the window that opened most recently.
        public func window(containing arrival: Date, through delivery: Date, in zone: TimeZone) -> DateInterval? {
            guard isValid, arrival <= delivery, delivery.timeIntervalSinceReferenceDate.isFinite,
                  arrival.timeIntervalSinceReferenceDate.isFinite else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let dayStart = calendar.startOfDay(for: arrival)

            return (-1...1).compactMap { offset -> DateInterval? in
                guard let day = calendar.date(byAdding: .day, value: offset, to: dayStart),
                      let weekday = Weekday(rawValue: calendar.component(.weekday, from: day)),
                      let minutes = arrivalMinutes[weekday],
                      let anchor = calendar.date(
                        bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day,
                        matchingPolicy: .nextTime, repeatedTimePolicy: .first
                      ),
                      calendar.isDate(anchor, inSameDayAs: day) else { return nil }
                let start = anchor.addingTimeInterval(-Double(minutesEarly) * 60)
                let end = anchor.addingTimeInterval(Double(minutesLate) * 60)
                guard start <= arrival, delivery < end else { return nil }
                return DateInterval(start: start, end: end)
            }.max { $0.start < $1.start }
        }
    }

    public struct Candidate: Codable, Equatable, Identifiable {
        public let id: UUID
        public let deliverAt: Date
        public let expiresAt: Date

        public func isReviewable(at now: Date) -> Bool {
            deliverAt <= now && now < expiresAt
        }

        public func isCurrent(at now: Date, schedule: Schedule, zone: TimeZone) -> Bool {
            let receivedAt = deliverAt.addingTimeInterval(-WorkplaceReminderPolicy.dwell)
            guard receivedAt <= now, now < expiresAt,
                  let window = schedule.window(containing: receivedAt, through: deliverAt, in: zone) else { return false }
            return expiresAt == min(window.end, deliverAt.addingTimeInterval(WorkplaceReminderPolicy.lifetime))
        }
    }

    public struct State: Codable, Equatable {
        public private(set) var candidate: Candidate?
        public private(set) var suppressUntil: Date?

        public init() {}

        @discardableResult
        public mutating func offer(
            at now: Date, id: UUID, schedule: Schedule, zone: TimeZone, hasActiveShift: Bool
        ) -> Candidate? {
            prune(at: now)
            let delivery = now.addingTimeInterval(WorkplaceReminderPolicy.dwell)
            guard !hasActiveShift, candidate == nil, suppressUntil.map({ now >= $0 }) ?? true,
                  let window = schedule.window(containing: now, through: delivery, in: zone) else { return nil }
            let expiresAt = min(window.end, delivery.addingTimeInterval(WorkplaceReminderPolicy.lifetime))
            let offer = Candidate(id: id, deliverAt: delivery, expiresAt: expiresAt)
            candidate = offer
            suppressUntil = max(window.end, delivery.addingTimeInterval(WorkplaceReminderPolicy.cooldown))
            return offer
        }

        // An old notification action must not withdraw a newer candidate.
        @discardableResult
        public mutating func withdraw(id: UUID? = nil) -> Candidate? {
            guard let candidate, id == nil || id == candidate.id else { return nil }
            self.candidate = nil
            return candidate
        }

        public mutating func prune(at now: Date) {
            if let candidate, now >= candidate.expiresAt { withdraw() }
            if let suppressUntil, now >= suppressUntil { self.suppressUntil = nil }
        }
    }
}
