import XCTest
import GratefulDayCore
@testable import GratefulDay

/// The days a widget holds: each starts at a real local midnight, and names
/// the same day the journal and Today's card would at that moment.
final class WidgetDayScheduleTests: XCTestCase {
    private func schedule(_ instant: String, _ zoneID: String) throws -> ([WidgetDay], TimeZone) {
        let zone = try XCTUnwrap(TimeZone(identifier: zoneID))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
        return (WidgetDaySchedule.days(from: now, timeZone: zone), zone)
    }

    /// Start of each day after today, as local "MM-dd HH:mm".
    private func starts(_ days: [WidgetDay], _ zone: TimeZone) -> [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "MM-dd HH:mm"
        return days.dropFirst().map { f.string(from: $0.date) }
    }

    func testHoldsNowThenTheNextSevenMidnights() throws {
        let (days, zone) = try schedule("2026-12-13T20:15:30Z", "America/New_York")
        XCTAssertEqual(days.map(\.dateString), (13...20).map { "2026-12-\($0)" })
        XCTAssertEqual(days[0].date, ISO8601DateFormatter().date(from: "2026-12-13T20:15:30Z"))
        XCTAssertEqual(starts(days, zone), (14...20).map { "12-\($0) 00:00" })
    }

    func testDaylightSavingChangesDoNotShiftMidnight() throws {
        // 23-hour day: 2027-03-14. 25-hour day: 2027-11-07.
        let (spring, zone) = try schedule("2027-03-13T23:30:00Z", "America/New_York")
        XCTAssertEqual(starts(spring, zone), (14...20).map { "03-\($0) 00:00" })
        XCTAssertEqual(spring[2].date.timeIntervalSince(spring[1].date), 23 * 3600)
        let (fall, _) = try schedule("2027-11-06T23:30:00Z", "America/New_York")
        XCTAssertEqual(starts(fall, zone), (7...13).map { String(format: "11-%02d 00:00", $0) })
        XCTAssertEqual(fall[2].date.timeIntervalSince(fall[1].date), 25 * 3600)
    }

    /// Cairo's clocks go from 00:00 to 01:00, so that day starts at 01:00.
    /// The days after it still start at midnight, also when the schedule
    /// is built on the day itself.
    func testAZoneThatSkipsMidnight() throws {
        let (before, zone) = try schedule("2026-04-23T12:00:00Z", "Africa/Cairo")
        XCTAssertEqual(starts(before, zone).prefix(3), ["04-24 01:00", "04-25 00:00", "04-26 00:00"])
        XCTAssertEqual(before.prefix(3).map(\.dateString), ["2026-04-23", "2026-04-24", "2026-04-25"])
        let (during, _) = try schedule("2026-04-24T12:00:00Z", "Africa/Cairo")
        XCTAssertEqual(starts(during, zone).prefix(2), ["04-25 00:00", "04-26 00:00"])
    }

    func testEitherSideOfTheDateLine() throws {
        let instant = "2026-12-31T10:30:00Z"
        let (east, _) = try schedule(instant, "Pacific/Kiritimati")  // UTC+14
        let (west, _) = try schedule(instant, "Pacific/Pago_Pago")   // UTC-11
        XCTAssertEqual(east[0].dateString, "2027-01-01")
        XCTAssertEqual(west[0].dateString, "2026-12-30")
        XCTAssertEqual(west[2].dateString, "2027-01-01", "across the year end")
    }

    func testLeapDay() throws {
        let (days, _) = try schedule("2028-02-27T12:00:00Z", "UTC")
        XCTAssertEqual(days.prefix(4).map(\.dateString), ["2028-02-27", "2028-02-28", "2028-02-29", "2028-03-01"])
    }

    /// Every entry names the day `DailyEntry.Day` (the journal, and Today's
    /// card) gives for that moment, and the moment before it is the day
    /// before: no entry starts early or late.
    func testEveryDayMatchesTheJournalsDayThrough2028() throws {
        for id in ["America/New_York", "Africa/Cairo", "Pacific/Chatham", "Pacific/Kiritimati", "UTC"] {
            let zone = try XCTUnwrap(TimeZone(identifier: id))
            var now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-13T09:41:00Z"))
            let end = try XCTUnwrap(ISO8601DateFormatter().date(from: "2029-01-01T00:00:00Z"))
            while now < end {
                let days = WidgetDaySchedule.days(from: now, timeZone: zone)
                XCTAssertEqual(days.count, WidgetDaySchedule.dayCount)
                for (index, day) in days.enumerated() {
                    XCTAssertEqual(day.dateString, DailyEntry.Day(containing: day.date, timeZone: zone).dateString)
                    guard index > 0 else { continue }
                    XCTAssertEqual(DailyEntry.Day(containing: day.date.addingTimeInterval(-1), timeZone: zone).dateString,
                                   days[index - 1].dateString, "\(id) \(day.dateString)")
                }
                now = days[days.count - 1].date
            }
        }
    }

    /// `current` follows the phone's zone, not one cached earlier: the zone
    /// changes here while this process still holds the old one.
    func testCurrentUsesThePhonesZone() throws {
        let saved = ProcessInfo.processInfo.environment["TZ"]
        defer {
            if let saved { setenv("TZ", saved, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
        }
        // 25 hours apart, so the two never share a date.
        let old = try XCTUnwrap(TimeZone(identifier: "Pacific/Pago_Pago"))
        let new = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
        let now = Date()
        setenv("TZ", old.identifier, 1)
        NSTimeZone.resetSystemTimeZone()
        XCTAssertEqual(WidgetDaySchedule.days(from: now, timeZone: .current), WidgetDaySchedule.days(from: now, timeZone: old))

        setenv("TZ", new.identifier, 1)
        XCTAssertEqual(WidgetDaySchedule.days(from: now, timeZone: .current), WidgetDaySchedule.days(from: now, timeZone: old),
                       "the old zone is still cached, so this test proves the reset")
        XCTAssertEqual(WidgetDaySchedule.current(now: now), WidgetDaySchedule.days(from: now, timeZone: new))
    }
}
