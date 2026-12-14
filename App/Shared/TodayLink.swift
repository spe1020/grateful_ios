import Foundation

/// Where a widget tap can go: one of three places on Today, and nothing else.
///
/// A link names a place only. It never carries a date, text or an account,
/// and it isn't logged (Audit L1). The scheme is deliberately not registered
/// in the app's Info.plist: iOS hands a widget's link straight to its own
/// app, and no other app or website can open it (L2).
enum TodayLink: String, CaseIterable {
    case gratitude, affirmation, wisdom

    private static let prefix = "gratefulday-widget://today/"

    var url: URL { URL(string: Self.prefix + rawValue)! }

    /// The whole link has to match. Anything extra or different is nil, which
    /// opens Today and does nothing more.
    init?(_ url: URL) {
        guard let match = Self.allCases.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = match
    }
}
