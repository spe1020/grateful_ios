#if DEBUG
import Foundation
import GratefulDayCore

/// UI tests only: `-uiTestShownDay 2026-12-17` makes Today's date heading and
/// card show that day, so an accessibility audit gets the same layout
/// whatever the date (P417). It changes only what's shown: reflections are
/// still read, saved and deleted under the real day. Release builds compile
/// this out.
@MainActor
enum UITestShownDay {
    static let argument = "-uiTestShownDay"

    static let day = day(in: ProcessInfo.processInfo.arguments)

    static func day(in arguments: [String]) -> JournalDay? {
        guard let i = arguments.firstIndex(of: argument), arguments.indices.contains(i + 1) else { return nil }
        return TodayEditorModel.parse(arguments[i + 1], timeZone: .current)
    }
}
#endif
