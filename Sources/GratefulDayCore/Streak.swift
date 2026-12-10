import Foundation

/// The writing streak, ported from web's `src/lib/streakUtils.ts` (web main
/// `3970dde`, P377). Pure: "today" is always passed in as a `YYYY-MM-DD`
/// string, never read from the clock here.
///
/// Days are the `d` dates of entries (interop §1.8), never `published_at`.
/// Stepping a day is Gregorian date arithmetic on the date string itself, in
/// UTC, so no time zone or DST change can skip or repeat a day.
public enum Streak {
    public struct Result: Equatable, Sendable {
        public var current: Int
        public var longest: Int
        /// Unique days, not events.
        public var total: Int
        /// Today's date is in the set.
        public var todayDone: Bool

        public init(current: Int, longest: Int, total: Int, todayDone: Bool) {
            self.current = current
            self.longest = longest
            self.total = total
            self.todayDone = todayDone
        }
    }

    /// Web's `MILESTONES`. `1` is the day-one "foundation" celebration (the
    /// first reflection), not a streak length; 7 and up are streak lengths.
    public static let milestones = [1, 7, 14, 30, 50, 100, 200, 365]

    /// The streak milestones (7 and up).
    public static var streakMilestones: [Int] { milestones.filter { $0 > 1 } }

    private static let utc: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    /// The day before a valid `YYYY-MM-DD`, or nil for anything else.
    public static func previousDay(_ dateString: String) -> String? {
        guard DailyEntry.isValidDateString(dateString) else { return nil }
        let p = dateString.split(separator: "-").compactMap { Int($0) }
        guard let date = utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)),
              let before = utc.date(byAdding: .day, value: -1, to: date) else { return nil }
        let c = utc.dateComponents([.year, .month, .day], from: before)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Web `calculateStreaks`. Only real Gregorian `YYYY-MM-DD` dates count
    /// (web `isValidDateString`); a Set already collapses duplicates.
    ///
    /// The current streak counts back from today when today is written, and
    /// from yesterday otherwise: it stays alive until a whole day is missed.
    /// Dates after today count toward `total` and `longest`, as on web
    /// (Prep R1); they can't touch `current`, which starts at today.
    public static func calculate(_ dates: Set<String>, today: String) -> Result {
        let valid = dates.filter(DailyEntry.isValidDateString)
        let todayDone = valid.contains(today)

        var current = 0
        var cursor = todayDone ? today : previousDay(today)
        while let day = cursor, valid.contains(day) {
            current += 1
            cursor = previousDay(day)
        }

        var longest = 0, run = 0
        var prev: String?
        for day in valid.sorted() {
            run = (prev != nil && previousDay(day) == prev) ? run + 1 : 1
            longest = max(longest, run)
            prev = day
        }
        return Result(current: current, longest: longest, total: valid.count, todayDone: todayDone)
    }

    /// The first milestone above `current`, or nil past 365 (web `getNextMilestone`).
    public static func nextMilestone(after current: Int) -> Int? {
        milestones.first { $0 > current }
    }

    /// Web `shouldShowMilestoneHint`: within 5 days or 25% of the next
    /// milestone, never below a 3-day streak, never past 365.
    public static func showsHint(_ current: Int) -> Bool {
        guard current >= 3, let next = nextMilestone(after: current) else { return false }
        let remaining = next - current
        return remaining <= 5 || Double(remaining) <= Double(next) * 0.25
    }
}
