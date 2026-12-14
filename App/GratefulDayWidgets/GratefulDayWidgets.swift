import SwiftUI
import WidgetKit

/// The widgets hold only bundled words and the phone's date. This extension
/// has no entitlements, network use or access to the journal, the account or
/// its key; `scripts/check_widget_contents.sh` checks the built product.
@main
struct GratefulDayWidgets: WidgetBundle {
    var body: some Widget {
        GratitudeWidget()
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
