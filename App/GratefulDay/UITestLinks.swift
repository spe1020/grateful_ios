#if DEBUG
import Foundation
import SwiftUI

/// Delivers a widget link to the running app for UI tests, with
/// `-uiTestLinks`. `XCUIApplication.open` can't: it always restarts the app,
/// so it only tests a cold start. Release builds compile this out.
///
/// The test posts a Darwin notification named for the place; the link then
/// goes through the same handler as a widget tap.
enum UITestLinks {
    static let argument = "-uiTestLinks"
    static let prefix = "app.gratefulday.uiTestLink."
    static let received = Notification.Name("UITestLinks.received")
    /// `unknown` stands for any link that isn't one of the three.
    static let places = TodayLink.allCases.map(\.rawValue) + ["unknown"]

    /// How many days ahead Today takes the date to be. It changes nothing by
    /// itself: Today moves at its next usual day check, such as a reopen.
    @MainActor static var daysAhead = Int(ProcessInfo.processInfo.environment["ZZDAY"] ?? "") ?? 0 // PROBE

    static func listen() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in UITestLinks.daysAhead += 1 }
        }, (prefix + "nextDay") as CFString, nil, .deliverImmediately)
        for place in places {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
                guard let name = name?.rawValue as String? else { return }
                NotificationCenter.default.post(name: UITestLinks.received, object: String(name.dropFirst(UITestLinks.prefix.count)))
            }, (prefix + place) as CFString, nil, .deliverImmediately)
        }
    }
}

extension View {
    func uiTestLinks(arguments: [String], perform: @escaping (URL) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITestLinks.received).receive(on: RunLoop.main)) { note in
            guard let place = note.object as? String, let url = URL(string: "gratefulday-widget://today/\(place)") else { return }
            perform(url)
        }
        .task { if arguments.contains(UITestLinks.argument) { UITestLinks.listen() } }
    }
}
#endif
