import Foundation
import WidgetKit
import DailyContent

/// The words a reading widget shows for one day, exactly as bundled.
struct WidgetReading: Equatable {
    enum Kind: CaseIterable {
        case affirmation, wisdom

        /// The label above the words, the same as on Today's card.
        var label: String { self == .affirmation ? "Daily Affirmation" : "Daily Wisdom" }
        var link: TodayLink { self == .affirmation ? .affirmation : .wisdom }
    }

    let kind: Kind
    let text: String
    /// Wisdom's author; affirmations have none.
    let author: String?

    /// VoiceOver reads all of it, even when the words on screen are cut.
    var spoken: String { [kind.label + ".", text, author].compactMap { $0 }.joined(separator: " ") }
}

/// The app's own bundled libraries and daily selection. Each widget loads
/// only the file it needs.
enum WidgetLibrary {
    private static let affirmations = try? AffirmationLibrary.bundled()
    private static let wisdom = try? WisdomLibrary.bundled()

    static func reading(_ kind: WidgetReading.Kind, forDate dateString: String) -> WidgetReading? {
        switch kind {
        case .affirmation:
            return affirmations?.affirmation(forDate: dateString).map { WidgetReading(kind: kind, text: $0, author: nil) }
        case .wisdom:
            return wisdom?.item(forDate: dateString).map { WidgetReading(kind: kind, text: $0.text, author: $0.author) }
        }
    }
}

/// One local day in a reading widget's timeline.
struct WidgetReadingDay: TimelineEntry, Equatable {
    let date: Date
    let dateString: String
    /// Nil when the content can't load: the widget then shows the gratitude
    /// question, with its link.
    let reading: WidgetReading?

    /// The days a widget holds (see `WidgetDaySchedule`), each with its words.
    static func all(_ kind: WidgetReading.Kind, on days: [WidgetDay] = WidgetDaySchedule.current(),
                    load: (WidgetReading.Kind, String) -> WidgetReading? = WidgetLibrary.reading) -> [WidgetReadingDay] {
        days.map { WidgetReadingDay(date: $0.date, dateString: $0.dateString, reading: load(kind, $0.dateString)) }
    }
}
