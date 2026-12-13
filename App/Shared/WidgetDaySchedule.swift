import Foundation
import WidgetKit
import DailyContent

/// One local day in a widget's timeline.
struct WidgetDay: TimelineEntry, Equatable {
    /// When the widget starts showing this day.
    let date: Date
    /// `YYYY-MM-DD`, from the same calculation as the journal and Today's card.
    let dateString: String
}

/// The days a widget holds: now, then the start of each of the next 7 local
/// days. If iOS reloads late, the days already held still change on time.
enum WidgetDaySchedule {
    static let dayCount = 8

    /// The schedule in the phone's current time zone. The widget runs in its
    /// own process, which can hold on to the zone it started with, so this
    /// resets the cached one first, as Today does on a zone change.
    static func current(now: Date = .now) -> [WidgetDay] {
        NSTimeZone.resetSystemTimeZone()
        return days(from: now, timeZone: .current)
    }

    /// Day starts come from the calendar, never "+24 hours": days are 23 or
    /// 25 hours long when daylight saving changes, and some zones skip
    /// midnight that day.
    static func days(from now: Date, timeZone: TimeZone) -> [WidgetDay] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let starts = (1..<dayCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
        }
        return ([now] + starts).map {
            WidgetDay(date: $0, dateString: LocalDate.string(containing: $0, timeZone: timeZone))
        }
    }
}
