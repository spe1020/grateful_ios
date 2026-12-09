import SwiftUI

/// Settings' "Privacy Policy" row (Chief P319). It opens the web policy in
/// the browser. Apple guideline 5.1.1(i) requires the link inside the app.
enum PrivacyPolicy {
    static let url = URL(string: "https://gratefulday.space/privacy")!

    /// UI tests only: with this launch argument, tapping the row records the
    /// URL it would open in an on-screen label instead of leaving the app.
    static let captureOpenURL = "-uiTestCaptureOpenURL"
}

struct PrivacyPolicyRow: View {
    #if DEBUG
    @State private var capturedURL: URL?
    private let capturing = ProcessInfo.processInfo.arguments.contains(PrivacyPolicy.captureOpenURL)
    #endif

    var body: some View {
        #if DEBUG
        if capturing {
            VStack(alignment: .leading) {
                link
                if let capturedURL {
                    Text(capturedURL.absoluteString)
                        .accessibilityIdentifier("uitest.openedURL")
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                capturedURL = url
                return .handled
            })
        } else {
            link
        }
        #else
        link
        #endif
    }

    private var link: some View {
        Link(destination: PrivacyPolicy.url) {
            Text("Privacy Policy")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("settings.privacyPolicy")
    }
}
