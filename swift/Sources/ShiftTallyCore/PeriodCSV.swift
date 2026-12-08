import Foundation

public enum PeriodCSV {
    public static func render(
        ledger: Ledger, period: DateInterval, through now: Date, rate: HourlyRate? = nil
    ) -> Data {
        let summary = ledger.summary(in: period, through: now)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let formatLocale = Locale(identifier: "en_US_POSIX")

        let header = [
            "record_type", "period_start_utc", "period_end_exclusive_utc", "as_of_utc",
            "shift_id", "shift_started_utc", "shift_ended_utc", "slice_start_utc", "slice_end_exclusive_utc",
            "elapsed_seconds", "unpaid_seconds", "net_seconds", "shift_open",
            "currency", "currency_fraction_digits", "hourly_rate_minor_units", "estimated_gross_minor_units"
        ]

        let context = [period.start, period.end, now].map { formatter.string(from: $0) }
        let payColumns: [String]
        if let rate {
            let estimated = rate.estimatedMinorUnits(netSeconds: summary.totals.net)
            payColumns = [
                rate.currencyCode, String(rate.fractionDigits), String(rate.minorUnitsPerHour),
                estimated.map { String($0) } ?? ""
            ]
        } else {
            payColumns = Array(repeating: "", count: 4)
        }
        func times(_ totals: WorkTotals) -> [String] {
            [totals.elapsed, totals.unpaid, totals.net].map {
                String(format: "%.6f", locale: formatLocale, $0)
            }
        }
        let totalRow = ["period_total"] + context + Array(repeating: "", count: 5)
            + times(summary.totals) + [""] + payColumns
        let shiftRows: [[String]] = summary.entries.map { entry in
            let shift = entry.shift
            let shiftColumns = [
                shift.id.uuidString, formatter.string(from: shift.start),
                shift.end.map { formatter.string(from: $0) } ?? "",
                formatter.string(from: entry.interval.start), formatter.string(from: entry.interval.end)
            ]
            return ["shift"] + context + shiftColumns + times(entry.totals)
                + [shift.end == nil ? "true" : "false"] + Array(repeating: "", count: 4)
        }
        let lines = ([header, totalRow] + shiftRows).map { $0.joined(separator: ",") }
        return Data(lines.joined(separator: "\r\n").appending("\r\n").utf8)
    }
}
