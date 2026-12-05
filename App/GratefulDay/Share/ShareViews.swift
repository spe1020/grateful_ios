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
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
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
                paragraph(preview.isPublicDay ? ShareCopy.secondLinePublic : ShareCopy.secondLinePrivate,
                          id: "share.secondLine")
                LabeledContent(ShareCopy.postingAs, value: accountName)
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.foreground)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("share.postingAs")
                if let shared {
                    paragraph(ShareCopy.alreadyShared(ShareCopy.time(shared.at)), id: "share.alreadyShared")
                }
                if let maybePosted {
                    paragraph(ShareCopy.alreadyTried(ShareCopy.time(maybePosted.attemptedAt)), id: "share.alreadyTried")
                }
                if let failure, let message = ShareCopy.statusMessage(failure) {
                    Text(message)
                        .font(GDFont.body.weight(.semibold))
                        .foregroundStyle(GDColor.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("share.failure")
                }
            }
            .padding(GDSpacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) { buttons }
        .background(GDColor.background.ignoresSafeArea())
        // No swipe-down while a send is in flight; otherwise swipe-down is Cancel.
        .interactiveDismissDisabled(isSending)
        .onAppear { titleFocused = true }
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
        .padding(GDSpacing.medium)
        .background(GDColor.background)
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
