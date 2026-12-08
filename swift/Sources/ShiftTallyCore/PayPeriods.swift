import Foundation

public enum PayCycle: String, CaseIterable, Codable, Hashable, Identifiable {
    case weekly, biweekly, monthly

    public var id: Self { self }

    public var title: String {
        switch self {
        case .weekly: "Weekly"
        case .biweekly: "Every two weeks"
        case .monthly: "Calendar month"
        }
    }

    fileprivate var days: Int {
        self == .biweekly ? 14 : 7
    }
}

public struct CalendarDay: Codable, Equatable {
    private let year: Int
    private let month: Int
    private let day: Int

    public static let defaultAnchor = CalendarDay(
        containing: Date(timeIntervalSinceReferenceDate: 0), in: civilCalendar
    )

    public init(containing instant: Date, in calendar: Calendar) {
        let fields = calendar.dateComponents([.year, .month, .day], from: instant)
        year = fields.year ?? 0
        month = fields.month ?? 0
        day = fields.day ?? 0
    }

    public func start(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
            .map { calendar.startOfDay(for: $0) }
    }

    fileprivate var civilDate: Date? {
        guard (1...9999).contains(year),
              let date = start(in: Self.civilCalendar),
              CalendarDay(containing: date, in: Self.civilCalendar) == self else { return nil }
        return date
    }

    fileprivate static var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

public struct HourlyRate: Codable, Equatable, Sendable {
    public let minorUnitsPerHour: Int64
    public let currencyCode: String

    private static let currencyDigits: [String: Int] = [
        "AUD": 2, "BHD": 3, "BRL": 2, "CAD": 2, "CHF": 2, "CNY": 2, "CZK": 2, "DKK": 2,
        "EUR": 2, "GBP": 2, "HKD": 2, "HUF": 2, "INR": 2, "ISK": 0, "JPY": 0, "KRW": 0,
        "KWD": 3, "MXN": 2, "NOK": 2, "NZD": 2, "OMR": 3, "PLN": 2, "RON": 2, "SEK": 2,
        "SGD": 2, "THB": 2, "USD": 2, "ZAR": 2
    ]

    public static var currencyCodes: [String] { currencyDigits.keys.sorted() }
    public var fractionDigits: Int { Self.currencyDigits[currencyCode] ?? 2 }
    public var amount: Decimal { majorUnits(for: minorUnitsPerHour) }

    public init(amount: Decimal, currencyCode: String) throws {
        guard let digits = Self.currencyDigits[currencyCode], !amount.isNaN, amount >= 0 else {
            throw PaySettingsError.invalidRate
        }
        var scaled = amount * Self.factor(digits)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard !scaled.isNaN, scaled == rounded, rounded <= Decimal(Int64.max) else {
            throw PaySettingsError.invalidRate
        }
        minorUnitsPerHour = NSDecimalNumber(decimal: rounded).int64Value
        self.currencyCode = currencyCode
    }

    public func estimatedMinorUnits(netSeconds: TimeInterval) -> Int64? {
        guard netSeconds.isFinite, netSeconds >= 0 else { return nil }
        var estimate = Decimal(netSeconds) * Decimal(minorUnitsPerHour) / 3600
        var rounded = Decimal()
        NSDecimalRound(&rounded, &estimate, 0, .plain)
        guard !rounded.isNaN, rounded <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public func majorUnits(for minorUnits: Int64) -> Decimal {
        Decimal(minorUnits) / Self.factor(fractionDigits)
    }

    private static func factor(_ digits: Int) -> Decimal {
        (0..<digits).reduce(Decimal(1)) { scale, _ in scale * 10 }
    }

    fileprivate func validated() throws -> HourlyRate {
        guard Self.currencyDigits[currencyCode] != nil, minorUnitsPerHour >= 0 else {
            throw PaySettingsError.invalidRate
        }
        return self
    }
}

public struct PaySettings: Codable, Equatable {
    public var cycle: PayCycle
    public var anchor: CalendarDay
    public var hourlyRate: HourlyRate?
    public var missedClockOutReminder: Bool

    public init(
        cycle: PayCycle = .weekly, anchor: CalendarDay = .defaultAnchor,
        hourlyRate: HourlyRate? = nil, missedClockOutReminder: Bool = false
    ) {
        self.cycle = cycle
        self.anchor = anchor
        self.hourlyRate = hourlyRate
        self.missedClockOutReminder = missedClockOutReminder
    }

    func validated() throws -> PaySettings {
        guard anchor.civilDate != nil else { throw PaySettingsError.invalidAnchor }
        return try PaySettings(
            cycle: cycle, anchor: anchor, hourlyRate: hourlyRate?.validated(),
            missedClockOutReminder: missedClockOutReminder
        )
    }
}

public extension WorkCalendar {
    func payPeriod(containing date: Date, settings: PaySettings) -> DateInterval? {
        if settings.cycle == .monthly {
            return calendar.dateInterval(of: .month, for: date)
        }
        let civil = CalendarDay.civilCalendar
        guard let anchor = settings.anchor.civilDate,
              let day = CalendarDay(containing: date, in: calendar).civilDate,
              let elapsed = civil.dateComponents([.day], from: anchor, to: day).day else { return nil }
        let days = settings.cycle.days
        let offset = (elapsed % days + days) % days
        guard let startDay = civil.date(byAdding: .day, value: -offset, to: day),
              let endDay = civil.date(byAdding: .day, value: days, to: startDay),
              let start = CalendarDay(containing: startDay, in: civil).start(in: calendar),
              let end = CalendarDay(containing: endDay, in: civil).start(in: calendar),
              start <= date, date < end else { return nil }
        return DateInterval(start: start, end: end)
    }
}

private enum PaySettingsError: LocalizedError {
    case invalidAnchor, invalidRate

    var errorDescription: String? {
        switch self {
        case .invalidAnchor: "Enter a valid pay period start date."
        case .invalidRate: "Enter a nonnegative hourly amount using the selected currency’s decimal places."
        }
    }
}
