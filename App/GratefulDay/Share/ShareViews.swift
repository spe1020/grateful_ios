import SwiftUI
import GratefulDayCore

/// Prep's approved copy (spec r2 §3–6, P300). Word for word.
@MainActor
enum ShareCopy {
    // §3 Today row
    static let privateStatus = "Saved to your private journal"
    static let button = "Share publicly…"
    static let buttonLabel = "Share publicly"
    static let buttonHint = "Shows what will be posted before anything is shared."

    // §4 Sheet
    static let title = "Share publicly?"
    static let body = "This posts today's reflection as a public Nostr note. Anyone can see it, copy it, and keep it, even if you delete it later."
    /// Audit F2. Only on a private day.
    static let secondLinePrivate = "Your journal entry stays encrypted. The text above will be public."
    /// Spec D3. On a day made public on the web: never says "encrypted".
    static let secondLinePublic = "This posts a separate public note. Your journal entry doesn't change."
    static let previewLabel = "Post preview"
    static let postingAs = "Posting as"
    static func alreadyShared(_ time: String) -> String {
        "You shared today's reflection at \(time). Sharing again posts a new note, and the earlier one stays."
    }
    static func alreadyTried(_ time: String) -> String {
        "You tried to share today's reflection at \(time), and it may have been posted. Sharing again could post it twice."
    }
    static let share = "Share publicly"
    static let sharing = "Sharing…"
    static let cancel = "Cancel"
    static let tryAgain = "Try again"

    // §5 Results
    static func sharedAt(_ time: String) -> String { "Shared publicly at \(time)." }
    static func acceptedBy(_ count: Int) -> String { count == 1 ? "Accepted by 1 relay." : "Accepted by \(count) relays." }
    static let notPosted = "Couldn't share. Nothing was posted. Your reflection is still saved privately."
    static let unconfirmed = "We couldn't confirm it was shared. It may have been posted. Try again to check — it won't post twice."
    static func pendingUnconfirmed(_ date: String) -> String {
        "We couldn't confirm your shared post from \(date). It may have been posted."
    }
    static func pendingNotPosted(_ date: String) -> String { "Your shared post from \(date) wasn't posted." }
    static let dontSend = "Don't send"

    /// "9:14 AM" in the person's locale.
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Dec 5" for a YYYY-MM-DD day, in the person's locale.
    static func day(_ dateString: String) -> String {
        guard let day = TodayEditorModel.parse(dateString, timeZone: .current) else { return dateString }
        return day.start.formatted(.dateTime.month(.abbreviated).day())
    }

    static func statusMessage(_ outcome: ShareOutcome) -> String? {
        switch outcome {
        case .shared: nil
        case .notPosted: notPosted
        case .unconfirmed: unconfirmed
        }
    }
}

/// The row under Today's editor: where the reflection is kept, and the
/// Share publicly… button (spec §3). On a day made public on the web, the
/// P42 label takes the status's place; there's never a second label.
struct ShareRow: View {
    let isPublicDay: Bool
    /// Shown only on Today, with an account, a ready editor and text.
    let showsButton: Bool
    let isSending: Bool
    let onShare: () -> Void

    var body: some View {
        // At the largest text sizes the status goes above the button.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: GDSpacing.small) {
                status
                Spacer(minLength: GDSpacing.small)
                button
            }
            VStack(alignment: .leading, spacing: GDSpacing.small) {
                status
                button
            }
        }
    }

    @ViewBuilder private var status: some View {
        if isPublicDay {
            PublicDayLabel(identifier: "today.public")
        } else {
            Label(ShareCopy.privateStatus, systemImage: "lock")
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today.privateStatus")
        }
    }

    @ViewBuilder private var button: some View {
        if showsButton {
            Button(action: onShare) {
                Label(ShareCopy.button, systemImage: "globe")
                    .font(GDFont.sectionLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .disabled(isSending)
            .accessibilityLabel(ShareCopy.buttonLabel)
            .accessibilityHint(ShareCopy.buttonHint)
            .accessibilityIdentifier("today.share")
        }
    }
}

/// "Shared publicly at 9:14 AM." and its relay count, for the rest of the day.
struct SharedLine: View {
    let shared: ShareRecords.Shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ShareCopy.sharedAt(ShareCopy.time(shared.at)))
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.foreground)
            Text(ShareCopy.acceptedBy(shared.relayCount))
                .font(.caption)
                .foregroundStyle(GDColor.mutedForeground)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.shared")
    }
}

/// After a kill or relaunch (or a share left unfinished), for the account it
/// belongs to only: what's known, Try again and Don't send (spec §5).
struct PendingShareLine: View {
    let pending: ShareRecords.Pending
    let isSending: Bool
    let onRetry: () -> Void
    let onDontSend: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            Text(pending.maybePosted ? ShareCopy.pendingUnconfirmed(ShareCopy.day(pending.date))
                                     : ShareCopy.pendingNotPosted(ShareCopy.day(pending.date)))
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.pendingShare")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: GDSpacing.medium) { buttons }
                VStack(alignment: .leading, spacing: GDSpacing.small) { buttons }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onRetry) {
            Text(isSending ? ShareCopy.sharing : ShareCopy.tryAgain)
                .font(GDFont.sectionLabel)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isSending)
        .accessibilityIdentifier("today.pendingShare.retry")
        Button(action: onDontSend) {
            Text(ShareCopy.dontSend)
                .font(GDFont.sectionLabel)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isSending)
        .accessibilityIdentifier("today.pendingShare.dontSend")
    }
}

/// The confirmation sheet (spec §4). The preview is `preview.content`, the
/// exact string that is signed: it is shown verbatim, never as Markdown.
struct ShareSheet: View {
    let preview: SharePreview
    let accountName: String
    let shared: ShareRecords.Shared?
    /// An earlier share of this day that may have been posted.
    let maybePosted: ShareRecords.Pending?
    let isSending: Bool
    /// The last attempt's result in this sheet, when it wasn't shared.
    let failure: ShareOutcome?
    let onShare: () -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void
    /// S13: set while the note's content holds a secret key. Share is then
    /// disabled, with no way to share anyway; Remove it edits the reflection.
    var keyFinding: SecretKeyGuard.Finding? = nil
    var onRemoveKey: () -> Void = {}
    @AccessibilityFocusState private var titleFocused: Bool

    @Environment(\.shareSheetLayout) private var reportLayout
    /// Measured: the sheet's height and the bottom block's natural height
    /// (the same in both modes: same content, same width).
    @State private var sheetHeight: CGFloat = 0
    @State private var blockHeight: CGFloat = 0

    /// Pinned only when the whole bottom block (second line, account,
    /// warnings, failure, buttons) fits in half the sheet (Chief, option A).
    static let pinnedShare: CGFloat = 0.5
    static func pins(block: CGFloat, sheet: CGFloat) -> Bool {
        block > 0 && sheet > 0 && block <= sheet * pinnedShare
    }

    var body: some View {
        // Audit F1, Chief option A. The second line stays under the preview
        // (Prep §4). When the bottom block fits, it's pinned above the
        // buttons and only the title, body and preview scroll. When it
        // doesn't (large text, warnings), everything is one scroll with the
        // buttons at the very end, so they can't be reached without passing
        // every line. Until measured, the safe single scroll is used.
        Group {
            if Self.pins(block: blockHeight, sheet: sheetHeight) {
                ScrollView { header }
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.scrollArea, $0) }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        block
                            .background(GDColor.background)
                            .overlay(alignment: .top) { Divider() }
                    }
                    .onAppear { reportLayout?(.pinnedMode, .zero) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        block
                    }
                }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.scrollArea, $0) }
                .onAppear { reportLayout?(.scrollMode, .zero) }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { sheetHeight = $0 }
        .background(GDColor.background.ignoresSafeArea())
        // No swipe-down while a send is in flight; otherwise swipe-down is Cancel.
        .interactiveDismissDisabled(isSending)
        .onAppear { titleFocused = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: GDSpacing.medium) {
            Text(ShareCopy.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
                .accessibilityIdentifier("share.title")
            paragraph(ShareCopy.body, id: "share.body")
            Text(verbatim: preview.content)
                .font(GDFont.body)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(GDSpacing.small)
                .background(RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous).fill(GDColor.card))
                .overlay(RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous)
                    .strokeBorder(GDColor.border, lineWidth: 1))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ShareCopy.previewLabel)
                .accessibilityValue(Text(verbatim: preview.content))
                .accessibilityIdentifier("share.preview")
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.preview, $0) }
        }
        .padding(GDSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// In reading order: what must be read before a tap, then the buttons.
    private var block: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            paragraph(preview.isPublicDay ? ShareCopy.secondLinePublic : ShareCopy.secondLinePrivate,
                      id: "share.secondLine")
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.secondLine, $0) }
            LabeledContent(ShareCopy.postingAs, value: accountName)
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.foreground)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("share.postingAs")
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.postingAs, $0) }
            if let shared {
                paragraph(ShareCopy.alreadyShared(ShareCopy.time(shared.at)), id: "share.alreadyShared")
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.alreadyShared, $0) }
            }
            if let maybePosted {
                paragraph(ShareCopy.alreadyTried(ShareCopy.time(maybePosted.attemptedAt)), id: "share.alreadyTried")
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.alreadyTried, $0) }
            }
            if let failure, let message = ShareCopy.statusMessage(failure) {
                Text(message)
                    .font(GDFont.body.weight(.semibold))
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("share.failure")
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.failure, $0) }
            }
            if let keyFinding {
                SecretKeyWarning(finding: keyFinding, inShareSheet: true, onRemove: onRemoveKey, idPrefix: "share")
                    .id(keyFinding)
            }
            buttons
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { reportLayout?(.buttons, $0) }
        }
        .padding(GDSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { blockHeight = $0 }
    }

    private var buttons: some View {
        VStack(spacing: GDSpacing.small) {
            if failure != nil {
                // Try again resends the same signed note (spec §5).
                Button(action: onRetry) {
                    Text(isSending ? ShareCopy.sharing : ShareCopy.tryAgain).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("share.retry")
            } else {
                Button(action: onShare) {
                    Text(isSending ? ShareCopy.sharing : ShareCopy.share).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("share.confirm")
                .disabled(keyFinding != nil)
                if maybePosted != nil {
                    Button(action: onRetry) {
                        Text(ShareCopy.tryAgain).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("share.retryEarlier")
                }
            }
            Button(role: .cancel, action: onCancel) {
                Text(ShareCopy.cancel).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("share.cancel")
        }
        .disabled(isSending)
    }

    private func paragraph(_ text: String, id: String) -> some View {
        Text(text)
            .font(GDFont.body)
            .foregroundStyle(GDColor.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }
}

extension SharePreview: Identifiable {
    var id: String { "\(owner)|\(dateString)" }
}

/// The ShareSheet areas a layout test measures (Audit F1).
enum ShareSheetLayoutPart: Sendable {
    case scrollArea, preview, secondLine, postingAs, alreadyShared, alreadyTried, failure, buttons
    /// Which mode the sheet is showing (reported with an empty rect).
    case pinnedMode, scrollMode
}

extension EnvironmentValues {
    /// Test seam: reports where the sheet's areas were laid out, in global
    /// coordinates. Nil in the app, where it does nothing.
    @Entry var shareSheetLayout: (@MainActor @Sendable (ShareSheetLayoutPart, CGRect) -> Void)? = nil
}
