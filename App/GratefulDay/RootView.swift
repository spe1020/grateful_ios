import SwiftUI

/// The three top-level places. Standard tab bar, so each is one tap from any
/// other and VoiceOver announces them as tabs.
enum AppTab: Hashable {
    case today, calendar, settings
}

struct RootView: View {
    /// First launch (and every cold launch) lands on Today.
    @State private var selection: AppTab = .today
    @State private var links = TodayLinkModel()
    @Environment(\.scenePhase) private var scenePhase
    /// A sheet is about to open that UIKit doesn't show yet: the publish
    /// disclosure, or the gap between two account sheets.
    private let isSheetWaiting: Bool

    init(isSheetWaiting: Bool = false) { self.isSheetWaiting = isSheetWaiting }

    var body: some View {
        TabView(selection: $selection) {
            TodayView(links: links, isSheetWaiting: isSheetWaiting)
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)
            CalendarView(selection: $selection)
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(AppTab.calendar)
            SettingsPlaceholderView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(GDColor.accent)
        .onOpenURL(perform: follow)
        #if DEBUG
        .uiTestLinks(arguments: ProcessInfo.processInfo.arguments, perform: follow)
        #endif
        .onChange(of: selection) { _, tab in if tab != .today { links.drop() } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background { links.drop() }
            if phase == .active { WidgetRefresh.request() }
        }
        // Midnight, a time-zone change or a clock change while the app is open.
        .onReceive(TodayDayRefresh.publisher().receive(on: RunLoop.main)) { _ in WidgetRefresh.request() }
    }

    /// A widget tap. With anything open, the app stays exactly where it is.
    private func follow(_ url: URL) {
        if links.receive(url, isAnythingOpen: isSheetWaiting || PresentedScreens.isAnyOpen) { selection = .today }
    }
}

#Preview("Light") { RootView().environment(JournalStore()).environment(ReminderModel()).environment(AccountModel()).environment(SyncService()).environment(ShareService()) }
#Preview("Dark") { RootView().environment(JournalStore()).environment(ReminderModel()).environment(AccountModel()).environment(SyncService()).environment(ShareService()).preferredColorScheme(.dark) }
