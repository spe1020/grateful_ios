import Foundation

/// The one calculation of "which day is it here", as the `YYYY-MM-DD` string
/// that picks the day's Wisdom, Affirmation and Reader and that a journal
/// entry carries as its `d` tag (interop spec §1.8, `DailyEntry.Day`).
public enum LocalDate {
    /// The local date containing `instant` in `timeZone`: always Gregorian,
    /// whatever calendar the device uses.
    public static func string(containing instant: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let parts = cal.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}
