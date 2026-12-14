import SwiftUI
import WidgetKit

/// The widgets hold only bundled words and the phone's date. This extension
/// has no entitlements, network use or access to the journal, the account or
/// its key; `scripts/check_widget_contents.sh` checks the built product.
@main
struct GratefulDayWidgets: WidgetBundle {
    var body: some Widget {
        GratitudeWidget()
        AffirmationWidget()
        WisdomWidget()
    }
}

struct GratitudeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.gratefulday.ios.widgets.gratitude", provider: DayProvider()) { _ in
            GratitudeWidgetEntryView()
        }
        .configurationDisplayName("Gratitude")
        .description("A quiet invitation to write.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct GratitudeWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GratitudeWidgetView(family: family)
            .widgetURL(TodayLink.gratitude.url)
    }
}

struct AffirmationWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.gratefulday.ios.widgets.affirmation", provider: ReadingProvider(kind: .affirmation)) {
            ReadingWidgetEntryView(reading: $0.reading)
        }
        .configurationDisplayName("Daily Affirmation")
        .description("Today's affirmation.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// Medium only: a small widget would cut most passages (Seth, 1ab37e31).
struct WisdomWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.gratefulday.ios.widgets.wisdom", provider: ReadingProvider(kind: .wisdom)) {
            ReadingWidgetEntryView(reading: $0.reading)
        }
        .configurationDisplayName("Daily Wisdom")
        .description("Today's passage and its author.")
        .supportedFamilies([.systemMedium])
    }
}

private struct ReadingWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let reading: WidgetReading?

    var body: some View { ReadingWidgetView(reading: reading, family: family) }
}

/// `DayProvider`'s schedule, with each day's words.
struct ReadingProvider: TimelineProvider {
    let kind: WidgetReading.Kind

    func placeholder(in context: Context) -> WidgetReadingDay { WidgetReadingDay.all(kind)[0] }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (WidgetReadingDay) -> Void) {
        completion(WidgetReadingDay.all(kind)[0])
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<WidgetReadingDay>) -> Void) {
        let days = WidgetReadingDay.all(kind)
        completion(Timeline(entries: days, policy: days.count > 1 ? .after(days[1].date) : .atEnd))
    }
}

/// Changes a widget at each local midnight, and asks iOS for a new schedule
/// after the first one: about one reload a day.
struct DayProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetDay { WidgetDaySchedule.current()[0] }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (WidgetDay) -> Void) {
        completion(WidgetDaySchedule.current()[0])
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<WidgetDay>) -> Void) {
        let days = WidgetDaySchedule.current()
        completion(Timeline(entries: days, policy: days.count > 1 ? .after(days[1].date) : .atEnd))
    }
}
