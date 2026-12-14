#if DEBUG
import Foundation

/// UI tests only: `-uiTestWisdom <item id>` shows that Wisdom item every day,
/// so a test that depends on the card's height gets the same layout whatever
/// the date (P417). An unknown id shows no Wisdom at all, so the test fails.
/// Release builds compile this out.
enum UITestWisdom {
    static let argument = "-uiTestWisdom"

    static let itemID = itemID(in: ProcessInfo.processInfo.arguments)

    static func itemID(in arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: argument) else { return nil }
        return arguments.indices.contains(i + 1) ? arguments[i + 1] : ""
    }
}
#endif
