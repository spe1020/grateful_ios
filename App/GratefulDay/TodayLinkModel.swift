import Observation
import UIKit
import WidgetKit

/// The one widget tap waiting for Today to act on it. Memory only.
///
/// A tap is dropped, never replayed, when something is open over the app.
/// That is checked twice: when the link arrives and right before Today acts,
/// because a sheet can appear while a cold start waits for the journal.
@MainActor
@Observable
final class TodayLinkModel {
    private(set) var pending: TodayLink?

    /// A link arrived. Returns whether to show Today; false leaves the app
    /// exactly where it is. A newer tap always replaces one still waiting.
    func receive(_ url: URL, isAnythingOpen: Bool) -> Bool {
        pending = isAnythingOpen ? nil : TodayLink(url)
        return !isAnythingOpen
    }

    /// Today is about to act: hands the link over once.
    func take(isAnythingOpen: Bool) -> TodayLink? {
        defer { pending = nil }
        return isAnythingOpen ? nil : pending
    }

    /// Another tab was chosen, or the app left the foreground.
    func drop() { pending = nil }
}

/// When Today can act on a waiting link.
struct TodayLinkGate: Equatable {
    let link: TodayLink?
    let isOnScreen: Bool
    let loadState: TodayEditorModel.LoadState?

    /// The card pages need no journal. The editor waits for it: while the
    /// journal is locked or unreadable, Today's own message shows. A day that
    /// can't be edited has nothing to focus, so its link ends there.
    var canAct: Bool {
        guard let link, isOnScreen else { return false }
        switch link {
        case .affirmation, .wisdom: return true
        case .gratitude: return loadState == .ready || loadState == .blocked
        }
    }
}

/// Whether a sheet, dialog, alert or cover is open anywhere in the app. Asks
/// UIKit, so screens added later are covered without listing them.
@MainActor
enum PresentedScreens {
    static var isAnyOpen: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            // Not the keyboard's windows, which sit above this level.
            .filter { $0.windowLevel == .normal }
            .contains { isPresenting($0.rootViewController) }
    }

    static func isPresenting(_ controller: UIViewController?) -> Bool {
        guard let controller else { return false }
        return controller.presentedViewController != nil || controller.children.contains(where: isPresenting)
    }
}

/// Asks iOS to rebuild the widgets. It reads and sends nothing.
enum WidgetRefresh {
    static func request() { WidgetCenter.shared.reloadAllTimelines() }
}
