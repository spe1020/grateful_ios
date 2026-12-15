import SwiftUI

/// Approved copy (MVP doc, "Local drafts are not backed up", Prep 2026-11-21;
/// Chief P3). Change only together with those documents.
enum PrivacyCopy {
    static let preAccountStatement = "Until you connect an account, nothing you write is published. Your reflections are saved only on this iPhone and aren't included in iCloud or iPhone backups. If you lose or replace this iPhone, or delete the app, they can't be recovered."
    /// While the backup exclusion has failed on this iPhone (Chief P10).
    /// Prep's final copy (scope doc, "Alternate pre-account statement").
    static let backupExclusionFailedStatement = "Until you connect an account, nothing you write is published. Your reflections are saved on this iPhone. We weren't able to keep them out of iCloud and iPhone backups on this iPhone, so they may be included in one. We'll keep trying each time you open the app. If you lose or replace this iPhone, or delete the app, they may not be recoverable."
    /// Before the first exclusion check of this launch (Chief P11): makes no
    /// claim either way. Prep's final copy ("Final journal copy", item 2).
    static let neutralStatement = "Until you connect an account, nothing you write is published. Your reflections are saved only on this iPhone. If you lose or replace this iPhone, or delete the app, they may not be recoverable."

    /// The statement that is true on this device right now: the backup
    /// claim only once exclusion is confirmed in effect (P10, P11).
    static func statement(exclusionChecked: Bool, exclusionFailed: Bool) -> String {
        if exclusionFailed { return backupExclusionFailedStatement }
        return exclusionChecked ? preAccountStatement : neutralStatement
    }

    /// The local status label for an entry (Chief P3). No synced state until M5.
    static let localOnlyLabel = "On this iPhone only"

    /// Chief P42, Prep's ruling: shown with a day that's public on the account.
    static let publicDayLabel = "This day is public. Anyone can read it."
}

/// Settings → Privacy.
struct PrivacyView: View {
    @Environment(JournalStore.self) private var store
    @Environment(AccountModel.self) private var account

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GDSpacing.medium) {
                if account.activeOwner != nil {
                    // Spec A acceptance 3: the sheet's two statements.
                    Text(DisclosureCopy.encrypted)
                        .accessibilityIdentifier("privacy.encrypted")
                    Text(DisclosureCopy.visible)
                } else {
                    // Never claims backup exclusion while it isn't in effect (P10).
                    Text(PrivacyCopy.statement(exclusionChecked: store.backupExclusionConfirmed,
                                               exclusionFailed: store.backupExclusionFailed))
                        .accessibilityIdentifier("privacy.statement")
                }
                NavigationLink(DisclosureCopy.learnMore) { DisclosureLearnMoreView() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("privacy.learnMore")
            }
            .font(GDFont.body)
            .foregroundStyle(GDColor.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(GDSpacing.medium)
        }
        .background(GDColor.background.ignoresSafeArea())
        .navigationTitle("Privacy")
    }
}

/// Chief P42: the line shown with a public day, on Today and in the day view.
/// Plain text, so VoiceOver reads it in order with the day.
struct PublicDayLabel: View {
    let identifier: String

    var body: some View {
        Label(PrivacyCopy.publicDayLabel, systemImage: "globe")
            .font(GDFont.sectionLabel)
            .foregroundStyle(GDColor.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
    }
}

/// Today's footer: the local status, one tap from the full statement.
struct LocalOnlyFooter: View {
    @State private var showingStatement = false

    var body: some View {
        Button {
            showingStatement = true
        } label: {
            Label(PrivacyCopy.localOnlyLabel, systemImage: "iphone")
                .font(GDFont.sectionLabel)
                .foregroundStyle(ProcessInfo.processInfo.arguments.contains("-zzPaleFooter") ? Color(red: 0.78, green: 0.76, blue: 0.74) : GDColor.mutedForeground) // PROBE
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("today.localOnly")
        .sheet(isPresented: $showingStatement) {
            NavigationStack {
                PrivacyView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingStatement = false }
                        }
                    }
            }
        }
    }
}

/// The Saving mark: an account day not yet saved to the account. One small
/// symbol with a short label; tapping it shows why, with no buttons.
struct SavingMark: View {
    let detail: String
    let identifier: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            Button { expanded.toggle() } label: {
                Label(SyncCopy.savingLabel, systemImage: "arrow.triangle.2.circlepath")
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.mutedForeground)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SyncCopy.savingVoiceOver)
            .accessibilityHint(expanded ? "" : detail)
            .accessibilityIdentifier(identifier)
            if expanded {
                Text(detail)
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier + "Detail")
            }
        }
    }
}

/// Shown instead of journal content whenever the store isn't open. Never an
/// empty journal.
struct JournalUnavailableView: View {
    @Environment(JournalStore.self) private var store

    static let lockedMessage = "Unlock your iPhone to open your journal."
    /// Prep (M2 copy review): says what happened to the data.
    static let failedMessage = "Your journal couldn't be opened just now. Nothing has been deleted."

    /// What a failed open says. After an unfinished "Delete account"
    /// some files may already be gone, so it uses the Delete account
    /// failure copy instead and never claims nothing was deleted.
    static func failedText(removalIncomplete: Bool) -> String {
        removalIncomplete ? AccountCopy.removeKeyOnly : failedMessage
    }
    /// Added after a "Try again" that fails again.
    static let repeatedFailureMessage = "If this keeps happening, try restarting your iPhone."

    @State private var failedRetries = 0

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            if case .failed = store.state {
                let _ = store.removalIncompleteVersion
                Text(Self.failedText(removalIncomplete: store.removalIncomplete))
                    .accessibilityIdentifier("journal.failedText")
                    .font(GDFont.body)
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                if failedRetries > 0 {
                    Text(Self.repeatedFailureMessage)
                        .font(GDFont.body)
                        .foregroundStyle(GDColor.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("journal.repeatedFailure")
                }
                Button("Try again") {
                    if store.removalIncomplete {
                        // Finish the removal the person already confirmed.
                        _ = store.removeAllData()
                    } else {
                        store.openIfPossible(protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
                    }
                    if case .failed = store.state { failedRetries += 1 }
                }
                .accessibilityIdentifier("journal.retry")
            } else {
                Label(Self.lockedMessage, systemImage: "lock")
                    .font(GDFont.body)
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("journal.unavailable")
    }
}
