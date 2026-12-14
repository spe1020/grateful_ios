import SwiftUI
import UIKit
import Combine
import GratefulDayCore

/// Today: the date, room for the day's wisdom (M4) and the editor, which
/// saves as you type.
struct TodayView: View {
    /// A widget tap waiting to be acted on.
    private let links: TodayLinkModel
    /// See `RootView.isSheetWaiting`.
    private let isSheetWaiting: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(JournalStore.self) private var store
    /// The local day, using the same day identity as entries on Nostr
    /// (`DailyEntry.Day`, interop spec §1.8). Re-read when the app becomes
    /// active and when the calendar day changes.
    @State private var day = JournalDay(containing: .now)
    @State private var editor: TodayEditorModel?
    @Environment(ReminderModel.self) private var reminder
    @Environment(AccountModel.self) private var account
    @Environment(SyncService.self) private var sync
    @Environment(ShareService.self) private var share
    @State private var showingRestore = false
    @State private var showingOtherAccount = false
    /// The day whose question "Reflect on this" pinned (kept for this session).
    @State private var pinnedDay: String?
    @State private var showingReminder = false
    /// Set aside, filtered to these items (P22); nil when closed.
    @State private var setAside: SetAsideFilter?
    /// Bumped after a dismiss so the plain fetch below is read again.
    @State private var earlierVersionsTick = 0
    /// M6: the conflict screen; the come-back line is hidden for this
    /// launch once dismissed, and returns on the next while choices are open.
    @State private var showingConflicts = false
    @State private var conflictLineDismissed = false
    /// The Today card's page, "YYYY-MM-DD|pageId" (device-local, not synced).
    @AppStorage(TodayCardSelection.defaultsKey) private var storedCardPage = ""
    /// The Today card's top is scrolled off the top of the screen.
    @State private var cardTopHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Share publicly (spec r2 §4): the open sheet's note, the last attempt's
    /// result in it when it wasn't shared, and the attempt in flight.
    @State private var sharePreview: SharePreview?
    @State private var shareFailure: ShareOutcome?
    @State private var shareTask: Task<Void, Never>?
    /// Reading Preferences (device-local, never published).
    @AppStorage(DailyReaders.weightsKey) private var storedReaderWeights = ""
    /// Whether the editor has focus: a held celebration waits until it
    /// doesn't (spec §6, don't interrupt typing).
    @State private var editorFocused = false
    /// A widget link asks for the editor's focus (true) or to put the
    /// keyboard away (false); the editor section clears it.
    @State private var focusRequest: Bool?
    /// Today is the tab on screen (a held celebration waits for it).
    @State private var isVisible = false

    init(links: TodayLinkModel = TodayLinkModel(), isSheetWaiting: Bool = false) {
        self.links = links
        self.isSheetWaiting = isSheetWaiting
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: GDSpacing.large) {
                    VStack(alignment: .leading, spacing: GDSpacing.dayLineGap) {
                        Text(TodayView.title(for: shownDay.day))
                            .font(GDFont.dateTitle)
                            .foregroundStyle(GDColor.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("today.date")
                            // VoiceOver order: date, Today card, question, editor.
                            .accessibilitySortPriority(5)
                        if let line = DayOfYear(day: shownDay.day) {
                            DayOfYearLine(line: line)
                                .accessibilitySortPriority(4.8)
                        }
                    }

                    // P377: the streak, directly under the date (spec §4).
                    if let editor, editor.loadState == .ready || editor.loadState == .blocked,
                       let streak = editor.streak, streak.total > 0 {
                        StreakStrip(streak: streak)
                            .accessibilitySortPriority(4.5)
                    }

                    if let editor, editor.showWelcomeBack {
                        Text(TodayEditorModel.welcomeBackMessage)
                            .font(GDFont.body)
                            .foregroundStyle(GDColor.mutedForeground)
                            .accessibilityIdentifier("today.welcomeBack")
                            .accessibilitySortPriority(4)
                    }

                    let pages = cardPages
                    if !pages.isEmpty {
                        TodayCard(pages: pages, selection: cardSelection(pageIds: pages.map(\.id)))
                            .onGeometryChange(for: Bool.self, of: { $0.frame(in: .scrollView).minY < 0 }) { cardTopHidden = $0 }
                            .id(Self.cardScrollID)
                            .accessibilitySortPriority(3)
                    }

                    if let wisdom = DailyWisdom.item(for: shownDay), pinnedDay == day.dateString, editor != nil {
                        PinnedQuestion(question: DailyWisdom.prompt(wisdom)) { pinnedDay = nil }
                            .accessibilitySortPriority(2)
                    }

                    if let context = store.container?.mainContext {
                        let repo = JournalRepository(context: context, activeOwner: account.activeOwner)
                        if account.state == .guest, (try? repo.flag(JournalFlag.restorePending)) == true {
                            Button(AccountCopy.stillLooking) { showingRestore = true }
                                .font(GDFont.sectionLabel)
                                .accessibilityIdentifier("today.stillLooking")
                        }
                        // Quiet lines only, never a modal (Chief P22; Prep's final copy).
                        let _ = earlierVersionsTick
                        if let replaced = try? repo.surfacedEarlierVersions(), !replaced.isEmpty {
                            ReplacedVersionsLine(versions: replaced, onOpen: { setAside = SetAsideFilter(ids: $0) }) { ids in
                                try? repo.dismissEarlierVersions(ids)
                                earlierVersionsTick += 1
                            }
                        }
                        if let owner = account.activeOwner {
                            let review = ConflictReview(context: context, owner: owner)
                            if let kept = try? review.keptBothNotice() {
                                KeptBothLine(kept: kept) {
                                    try? review.clearKeptBothNotice()
                                    earlierVersionsTick += 1
                                }
                            }
                            if !conflictLineDismissed, let open = try? review.load().items, !open.isEmpty {
                                ConflictComeBackLine(dates: open.map(\.dateString), onOpen: { showingConflicts = true }) {
                                    conflictLineDismissed = true
                                }
                            }
                        }
                        if let owner = account.activeOwner,
                           let line = try? ConflictReview(context: context, owner: owner).dayLine(day.dateString, isToday: true),
                           !line.opensScreen {
                            Text(ConflictCopy.dayLine(line))
                                .font(GDFont.sectionLabel)
                                .foregroundStyle(GDColor.foreground)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("today.tooLong")
                        } else if let owner = account.activeOwner,
                           let line = try? ConflictReview(context: context, owner: owner).dayLine(day.dateString, isToday: true) {
                            Button { showingConflicts = true } label: {
                                Text(ConflictCopy.dayLine(line))
                                    .font(GDFont.sectionLabel)
                                    .foregroundStyle(GDColor.foreground)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("today.conflict")
                        } else if let kept = try? repo.dayLineSetAsideVersions(day.dateString), !kept.isEmpty {
                            EarlierVersionLine { setAside = SetAsideFilter(ids: Set(kept.map(\.id))) }
                                .accessibilityIdentifier("today.earlierVersion")
                        }
                        if let other = try? repo.otherAccountText(for: day.dateString) {
                            // P311: a 44 pt tap target (the bare text button was 18 pt),
                            // and foreground text like the conflict line above: the
                            // accent tint failed the audit's contrast check.
                            Button { showingOtherAccount = true } label: {
                                Text(AccountCopy.alsoWroteToday)
                                    .font(GDFont.sectionLabel)
                                    .foregroundStyle(GDColor.foreground)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("today.otherAccount")
                            .sheet(isPresented: $showingOtherAccount) {
                                NavigationStack { OtherAccountEntryView(dateString: day.dateString, text: other) }
                            }
                        }
                    }

                    if let editor {
                        let isPublicDay = store.container.map({ JournalRepository(context: $0.mainContext, activeOwner: account.activeOwner)
                            .showsPublicLabel(day.dateString) }) == true
                        TodayEditorSection(model: editor, ownerPubkey: account.activeOwner, isFocused: $editorFocused, focusRequest: $focusRequest, shareRow: ShareRowConfig(
                            isPublicDay: isPublicDay,
                            showsButton: showsShareButton(editor),
                            isSending: share.isSending,
                            onShare: { openShare(isPublicDay: isPublicDay) }),
                            onDeleted: {
                                if let owner = account.activeOwner { share.reflectionDeleted(owner: owner, date: day.dateString) }
                            })
                            .accessibilitySortPriority(1)
                        // Chief P42: a day public on the account says so while it's
                        // edited. With a reflection, the share row carries it instead.
                        if isPublicDay, !TodayEditorSection.showsShareRow(editor) {
                            PublicDayLabel(identifier: "today.public")
                                .accessibilitySortPriority(1)
                        }
                        if let owner = account.activeOwner {
                            if let shared = share.shared(owner: owner, date: day.dateString) {
                                SharedLine(shared: shared)
                            }
                            if let pending = share.newestPending(owner: owner) {
                                PendingShareLine(pending: pending, isSending: share.isSending,
                                                 onRetry: { retryShare(owner: owner, date: pending.date, inSheet: false) },
                                                 onDontSend: { share.dontSend(owner: owner, date: pending.date) })
                            }
                        }
                        if editor.showReminderOffer, !reminder.isOn {
                            ReminderOffer(onChoose: {
                                editor.dismissReminderOffer()
                                showingReminder = true
                            }, onDismiss: { editor.dismissReminderOffer() })
                        }
                    } else {
                        // Never an empty Today when the journal can't be read.
                        JournalUnavailableView()
                            .accessibilitySortPriority(1)
                    }

                    // Chief P25: follows today's row. Only an imported day still
                    // matching its relay version drops the label.
                    switch store.container.map({ JournalRepository(context: $0.mainContext, activeOwner: account.activeOwner)
                        .dayMark(day.dateString) }) ?? .localOnly {
                    case .localOnly:
                        if ProcessInfo.processInfo.arguments.contains("-zzPlain") { // PROBE: the app's own footer
                            LocalOnlyFooter()
                        } else {
                            LocalOnlyFooter()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .trailing) { ZZUnlabelled() }
                        }
                    case .saving:
                        SavingMark(detail: SyncService.savingDetail(
                            sync, text: store.container.flatMap { try? JournalRepository(context: $0.mainContext, activeOwner: account.activeOwner).text(for: day) } ?? "",
                            isToday: true), identifier: "today.saving")
                    case .none:
                        EmptyView()
                    }
                }
                .padding(.horizontal, GDSpacing.medium)
                .padding(.top, GDSpacing.todayTop)
                .padding(.bottom, GDSpacing.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The card takes each page's own height. From deep inside a tall
            // page, a shorter one would land off the top of the screen, so
            // bring the new page's start into view.
            .onChange(of: storedCardPage) { _, _ in
                guard cardTopHidden else { return }
                withAnimation(reduceMotion ? nil : TodayCard.pageChange) { scroll.scrollTo(Self.cardScrollID, anchor: .top) }
            }
            .onChange(of: linkGate, initial: true) { _, gate in
                guard gate.canAct, let link = links.take(isAnythingOpen: isAnythingOpen) else { return }
                open(link)
                if link != .gratitude, cardTopHidden { scroll.scrollTo(Self.cardScrollID, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            // P59: room below the last line for the floating tab bar, so
            // "On this iPhone only" can be scrolled fully above it.
            .contentMargins(.bottom, GDSpacing.tabBarClearance, for: .scrollContent)
            .background(GDColor.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            }
            .sheet(item: $setAside) { filter in
                NavigationStack { SetAsideView(only: filter.ids) }
            }
            .sheet(isPresented: $showingConflicts, onDismiss: {
                earlierVersionsTick += 1
                editor?.reloadIfClean()
            }) {
                if let context = store.container?.mainContext, let owner = account.activeOwner {
                    NavigationStack {
                        ConflictReviewView(review: ConflictReview(context: context, owner: owner)) { showingConflicts = false }
                    }
                }
            }
            .sheet(isPresented: $showingRestore) {
                NavigationStack {
                    RestoreView(onImport: { showingRestore = false }, onDone: { _ in showingRestore = false })
                }
            }
            .sheet(item: $sharePreview, onDismiss: closeShare) { preview in
                ShareSheet(preview: preview,
                           accountName: AccountView.shortNpub(preview.owner),
                           shared: share.shared(owner: preview.owner, date: preview.dateString),
                           maybePosted: share.pending(owner: preview.owner, date: preview.dateString).flatMap { $0.maybePosted ? $0 : nil },
                           isSending: share.isSending,
                           failure: shareFailure,
                           onShare: { confirmShare(preview) },
                           onRetry: { retryShare(owner: preview.owner, date: preview.dateString, inSheet: true) },
                           onCancel: closeShare,
                           keyFinding: SecretKeyGuard.finding(in: preview.content, ownerPubkey: preview.owner),
                           onRemoveKey: { removeKeyFromShare(preview) })
            }
            .sheet(item: Binding(
                get: { editor?.celebration.map(CelebrationItem.init) },
                set: { if $0 == nil { editor?.dismissCelebration() } })) { item in
                CelebrationSheet(milestone: item.milestone) { editor?.dismissCelebration() }
            }
            .onChange(of: CelebrationGate(held: editor?.heldCelebration, canPresent: canPresentCelebration),
                      initial: true) { _, gate in
                if gate.held != nil, gate.canPresent { editor?.presentHeldCelebration() }
            }
            .sheet(isPresented: $showingReminder) {
                NavigationStack {
                    ReminderView(model: reminder)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingReminder = false }
                            }
                        }
                }
            }
        }
        // Rebuilt when the store is replaced or the connected account changes
        // (P17: the editor writes the active owner's row, otherwise guest).
        .onChange(of: EditorIdentity(container: store.container.map(ObjectIdentifier.init), owner: account.activeOwner),
                  initial: true) { _, identity in
            editor?.flush()
            editorFocused = false
            if let container = store.container {
                editor = TodayEditorModel(repository: JournalRepository(context: container.mainContext,
                                                                        activeOwner: identity.owner), day: day)
            } else {
                editor = nil
            }
            // Another account, or the store changed: no sheet stays open for
            // it, and the records are read again (sign-out and removal change them).
            closeShare()
            share.reload()
            dropSharesOfDeletedDays()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                refreshDay()
                // Retry anything a lock or failure left unsaved.
                editor?.flush()
                dropSharesOfDeletedDays()
            default:
                editor?.flush()
            }
            // Spec §4: going to the background sends nothing.
            if phase == .background { closeShare() }
        }
        // Midnight: the sheet was for the day before (spec §4).
        .onChange(of: day) { _, _ in closeShare() }
        // Leaving Today: save what's typed, then publish it now rather than
        // after the quiet time (Prep §2.2 R2). An open share sheet sends nothing.
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            closeShare()
            editor?.flush()
            sync.flushPendingSave()
        }
        .onChange(of: sync.status) { _, status in
            if case .done = status { editor?.reloadIfClean() }
        }
        .onReceive(NotificationCenter.default
            .publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)
            .receive(on: RunLoop.main)) { _ in
            editor?.flush()
        }
        .onReceive(NotificationCenter.default
            .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: RunLoop.main)) { _ in
            editor?.retryIfReadFailed()
            editor?.flush()
        }
        // Midnight, a time-zone change or a clock change (spec 10a). Posted on
        // an arbitrary thread: hop to main before touching @State.
        .onReceive(TodayDayRefresh.publisher().receive(on: RunLoop.main)) { _ in
            NSTimeZone.resetSystemTimeZone()
            refreshDay()
        }
    }

    /// A held celebration shows only on a visible Today, with the editor
    /// unfocused and no other sheet up (spec §6).
    private var canPresentCelebration: Bool {
        isVisible && scenePhase == .active && !editorFocused && !hasSheetUp
    }

    /// One of Today's own sheets, other than a celebration.
    private var hasSheetUp: Bool {
        sharePreview != nil || setAside != nil
            || showingConflicts || showingRestore || showingReminder || showingOtherAccount
    }

    // MARK: Widget links

    private var linkGate: TodayLinkGate {
        TodayLinkGate(link: links.pending, isOnScreen: isVisible && scenePhase == .active, loadState: editor?.loadState)
    }

    /// Also counts sheets that were just asked for and that UIKit doesn't
    /// show yet, including a celebration about to appear.
    private var isAnythingOpen: Bool {
        isSheetWaiting || hasSheetUp || editor?.celebration != nil
            || (editor?.heldCelebration != nil && canPresentCelebration)
            || PresentedScreens.isAnyOpen
    }

    /// Shows the link's place on today's date. It never reads, sets or
    /// reloads the text; if the day changed, the usual day change saves first.
    private func open(_ link: TodayLink) {
        refreshDay()
        switch link {
        case .gratitude:
            if editor?.isEditable == true { focusRequest = true }
        case .affirmation, .wisdom:
            let kind: TodayCardKind = link == .wisdom ? .wisdom : .affirmation
            storedCardPage = TodayCardSelection.stored(today: day.dateString, pageId: kind.rawValue)
            if editorFocused { focusRequest = false }
        }
    }

    // MARK: Share publicly (spec r2 §3–5)

    /// Today, an account, a ready editor with text, and a note to build.
    private func showsShareButton(_ editor: TodayEditorModel) -> Bool {
        guard account.activeOwner != nil, TodayEditorSection.showsShareRow(editor) else { return false }
        return DailyWisdom.item(for: day) != nil && DailyAffirmation.text(for: day) != nil
    }

    /// Save first (D4); a failed save shows the editor's error and opens nothing.
    private func openShare(isPublicDay: Bool) {
        guard let editor, let owner = account.activeOwner, let context = store.container?.mainContext,
              showsShareButton(editor), editor.flush() else { return }
        // "Stays encrypted" only for a row that is private; anything else
        // (public, or unreadable) gets the public-day line (Seth, P300).
        let row = try? JournalRepository(context: context, activeOwner: owner).entry(for: day.dateString)
        let saysPublic = isPublicDay || row?.isPrivate != true
        guard let preview = SharePreview.make(owner: owner, day: day, notesText: editor.text, isPublicDay: saysPublic)
        else { return }
        shareFailure = nil
        sharePreview = preview
    }

    /// S13: Remove it in the share sheet removes the key from the
    /// reflection itself, saves, and rebuilds the preview from the new text.
    private func removeKeyFromShare(_ preview: SharePreview) {
        guard let editor, account.activeOwner == preview.owner, preview.dateString == day.dateString else { return }
        editor.removeKeys(ownerPubkey: preview.owner)
        guard editor.flush(),
              let updated = SharePreview.make(owner: preview.owner, day: day, notesText: editor.text,
                                              isPublicDay: preview.isPublicDay) else {
            closeShare()
            return
        }
        shareFailure = nil
        sharePreview = updated
    }

    /// Whether `preview` may still be sent: same account, same day, the sheet
    /// still open and the app not in the background. Checked again right
    /// before anything is sent.
    private func stillCurrent(_ owner: String, date: String, inSheet: Bool) -> @MainActor () -> Bool {
        { [account] in
            account.activeOwner == owner
                && UIApplication.shared.applicationState != .background
                && (!inSheet || (sharePreview?.owner == owner && sharePreview?.dateString == date
                                 && JournalDay(containing: .now).dateString == date))
        }
    }

    private func confirmShare(_ preview: SharePreview) {
        guard shareTask == nil else { return }
        // The account shown is the account that signs.
        guard let key = account.connectedKey(), key.pubkey == preview.owner else {
            shareFailure = .notPosted
            return
        }
        let isCurrent = stillCurrent(preview.owner, date: preview.dateString, inSheet: true)
        shareTask = Task {
            let outcome = await share.share(preview, secret: key.secret, isCurrent: isCurrent)
            shareTask = nil
            if case .shared = outcome { closeShare() } else if sharePreview?.id == preview.id { shareFailure = outcome }
        }
    }

    private func retryShare(owner: String, date: String, inSheet: Bool) {
        guard shareTask == nil else { return }
        let isCurrent = stillCurrent(owner, date: date, inSheet: inSheet)
        shareTask = Task {
            let outcome = await share.retry(owner: owner, date: date, isCurrent: isCurrent)
            shareTask = nil
            guard inSheet, let outcome else { return }
            if case .shared = outcome { closeShare() } else { shareFailure = outcome }
        }
    }

    /// Cancel, swipe down, background, another account, midnight, leaving
    /// Today: the sheet closes and an attempt still waiting sends nothing.
    private func closeShare() {
        shareTask?.cancel()
        shareTask = nil
        sharePreview = nil
        shareFailure = nil
    }

    /// A pending share whose day was deleted (here or elsewhere) is dropped.
    private func dropSharesOfDeletedDays() {
        guard let owner = account.activeOwner, let context = store.container?.mainContext else { return }
        let repo = JournalRepository(context: context, activeOwner: owner)
        share.dropPending(owner: owner) { date in
            guard let entry = try? repo.entry(for: date) else { return true }  // unreadable: keep it
            return entry.deletedAt == nil && !EntryNotes.split(entry.notesText).isEmpty
        }
    }

    private static let cardScrollID = "todayCard.scroll"

    private func refreshDay() {
        day = TodayDayRefresh.refresh(current: day, editor: editor, now: TodayDayRefresh.now, timeZone: .current)
    }

    /// The day the date heading and the card show: always `day`, except in a
    /// UI test that fixes it. Everything about the journal uses `day`.
    private var shownDay: JournalDay {
        #if DEBUG
        UITestShownDay.day ?? day
        #else
        day
        #endif
    }

    /// The Today card's pages, in fixed order: Wisdom, Affirmation, Readers.
    private var cardPages: [TodayCardPage] {
        TodayCardPage.pages(
            wisdom: DailyWisdom.item(for: shownDay).map { wisdom in
                AnyView(WisdomCard(item: wisdom, isPinned: pinnedDay == day.dateString) { pinnedDay = day.dateString })
            },
            affirmation: DailyAffirmation.text(for: shownDay).map { AnyView(AffirmationPage(text: $0)) },
            readers: DailyReaders.reader(for: shownDay, weights: DailyReaders.weights(stored: storedReaderWeights))
                .map { AnyView(ReaderPage(item: $0)) })
    }

    private func cardSelection(pageIds: [String]) -> Binding<String?> {
        Binding(
            get: { TodayCardSelection.page(stored: storedCardPage, today: day.dateString, pageIds: pageIds) },
            set: { id in
                guard let id else { return }
                storedCardPage = TodayCardSelection.stored(today: day.dateString, pageId: id)
            })
    }

    /// The date in the user's locale, e.g. "Saturday, November 21".
    static func title(for day: DailyEntry.Day) -> String {
        let midnight = Date(timeIntervalSince1970: TimeInterval(day.publishedAt))
        return midnight.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// "Day 346 of 365": the day's place in its year, in the user's calendar and
/// time zone, as the date title above it is.
struct DayOfYear: Equatable {
    let number: Int
    let count: Int

    init?(day: DailyEntry.Day, calendar: Calendar = .current) {
        let date = Date(timeIntervalSince1970: TimeInterval(day.publishedAt))
        guard let number = calendar.ordinality(of: .day, in: .year, for: date),
              let count = calendar.range(of: .day, in: .year, for: date)?.count else { return nil }
        self.number = number
        self.count = count
    }

    var dayText: String { "Day \(number)" }
    var ofText: String { " of \(count)" }
}

private struct DayOfYearLine: View {
    let line: DayOfYear

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("today.dayOfYear")
    }

    private var text: AttributedString {
        var day = AttributedString(line.dayText)
        day.font = GDFont.dayLineStrong
        day.foregroundColor = GDColor.accentText
        var of = AttributedString(line.ofText)
        of.font = GDFont.dayLine
        of.foregroundColor = GDColor.dayLineText
        return day + of
    }
}

/// The writing area, its notes and the delete action.
/// What Today's share row needs (spec §3).
struct ShareRowConfig {
    let isPublicDay: Bool
    let showsButton: Bool
    let isSending: Bool
    let onShare: () -> Void
}

private struct TodayEditorSection: View {
    @Environment(JournalStore.self) private var store
    @Bindable var model: TodayEditorModel
    /// The connected account, for S13's own-key check; nil for a guest.
    let ownerPubkey: String?
    @Binding var isFocused: Bool
    @Binding var focusRequest: Bool?
    let shareRow: ShareRowConfig
    let onDeleted: () -> Void
    @State private var confirmingDelete = false
    @FocusState private var editorFocused: Bool
    @State private var deleteFailed = false
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 180

    static let placeholder = GratitudeQuestion.text

    /// The share row shows under a ready editor that has text.
    static func showsShareRow(_ model: TodayEditorModel) -> Bool { model.isEditable && model.hasReflection }
    static let deleteTitle = "Delete this reflection? This can't be undone."

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            switch model.loadState {
            case .readFailed:
                VStack(alignment: .leading, spacing: GDSpacing.small) {
                    Text(JournalUnavailableView.failedText(removalIncomplete: store.removalIncomplete))
                        .font(GDFont.body)
                        .foregroundStyle(GDColor.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { model.load() }
                        .accessibilityIdentifier("today.retryRead")
                }
                .accessibilityIdentifier("today.readFailed")
            case .loading:
                ProgressView().accessibilityHidden(true)
            case .blocked:
                VStack(alignment: .leading, spacing: GDSpacing.small) {
                    Text(SyncCopy.blockedDay)
                        .font(GDFont.sectionLabel)
                        .foregroundStyle(GDColor.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("today.blocked")
                    ForEach(Array(EntryNotes.split(model.text).enumerated()), id: \.offset) { _, note in
                        Text(note)
                            .font(GDFont.body)
                            .foregroundStyle(GDColor.foreground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .ready:
                editor
            }
        }
    }

    private var editor: some View {
        // Read so a refused edit redraws the editor from the kept text.
        let _ = model.refusedEdits
        return VStack(alignment: .leading, spacing: GDSpacing.small) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(
                    get: { model.text },
                    set: { model.edit($0) }
                ))
                .font(GDFont.body)
                .foregroundStyle(GDColor.foreground)
                .scrollContentBackground(.hidden)
                .padding(GDSpacing.small)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .focused($editorFocused)
                .onChange(of: editorFocused, initial: true) { _, focused in isFocused = focused }
                .onChange(of: focusRequest, initial: true) { _, request in
                    guard let request else { return }
                    editorFocused = request
                    focusRequest = nil
                }
                .accessibilityLabel("Today's reflection")
                .accessibilityIdentifier("today.editor")
                .toolbar {
                    // The keyboard covers the tab bar; this puts it away
                    // (typing is already saved as you go).
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { editorFocused = false }
                            .accessibilityIdentifier("today.keyboardDone")
                    }
                }

                if model.text.isEmpty {
                    Text(Self.placeholder)
                        .font(GDFont.body)
                        .foregroundStyle(GDColor.mutedForeground)
                        .padding(.horizontal, GDSpacing.small + 5)
                        .padding(.vertical, GDSpacing.small + 8)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("today.placeholder")
                }
            }
            .cardSurface(fill: GDColor.card, border: GDColor.border)

            // S13: directly below the text field, while the text holds a key.
            if let finding = model.keyFinding(ownerPubkey: ownerPubkey) {
                SecretKeyWarning(finding: finding, onRemove: { model.removeKeys(ownerPubkey: ownerPubkey) })
                    .id(finding)
            }
            if let error = model.saveError {
                Text(error)
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.saveError")
            }
            if model.isNearlyFull {
                Text(TodayEditorModel.nearlyFullMessage)
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.nearlyFull")
            }
            if Self.showsShareRow(model) {
                ShareRow(isPublicDay: shareRow.isPublicDay, showsButton: shareRow.showsButton,
                         isSending: shareRow.isSending, onShare: shareRow.onShare)
            }
            if model.hasReflection {
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete reflection", systemImage: "trash")
                        .font(GDFont.sectionLabel)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("today.delete")
            }
        }
        .confirmationDialog(Self.deleteTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do {
                    try model.deleteReflection()
                    onDeleted()
                } catch { deleteFailed = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't delete just now. Your reflection is still here.", isPresented: $deleteFailed) {
            Button("OK", role: .cancel) {}
        }
    }
}

#Preview("Light") { TodayView().environment(JournalStore()).environment(ReminderModel()).environment(AccountModel()).environment(SyncService()).environment(ShareService()) }
#Preview("Dark, largest text") {
    TodayView()
        .environment(JournalStore())
        .environment(ReminderModel())
        .environment(AccountModel()).environment(SyncService()).environment(ShareService())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility5)
}

/// The celebration sheet's item.
struct CelebrationItem: Identifiable {
    let milestone: Int
    var id: Int { milestone }
}

/// What decides whether a held celebration can show now.
struct CelebrationGate: Equatable {
    let held: Int?
    let canPresent: Bool
}

/// What the editor depends on: the store and the connected account.
struct EditorIdentity: Equatable {
    let container: ObjectIdentifier?
    let owner: String?
}

/// Another account's reflection, read-only, with its label (Prep, "Days
/// from another account"). No edit or delete controls.
struct OtherAccountEntryView: View {
    let dateString: String
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GDSpacing.medium) {
                Label(AccountCopy.fromAnotherAccount, systemImage: "person.crop.circle.badge.questionmark")
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.foreground)
                    .accessibilityIdentifier("otherAccount.label")
                Text(AccountCopy.fromAnotherAccountExplain)
                    .font(.caption)
                    .foregroundStyle(GDColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(EntryNotes.split(text).enumerated()), id: \.offset) { _, note in
                    Text(note)
                        .font(GDFont.body)
                        .foregroundStyle(GDColor.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(GDSpacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(GDColor.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// When Today re-checks the date, and what it moves to. The card and the
/// editor share `TodayView.day`, so they always show the same day (spec 10a).
enum TodayDayRefresh {
    /// Midnight, a time-zone change, and a system clock change (Seth's
    /// decision 3, 58d27316). All run the same existing day-change refresh.
    static let notifications: [Notification.Name] = [
        .NSCalendarDayChanged,
        .NSSystemTimeZoneDidChange,
        UIApplication.significantTimeChangeNotification,
    ]

    /// The phone's clock. Debug builds can be moved on by a UI test.
    @MainActor
    static var now: Date {
        #if DEBUG
        Calendar.current.date(byAdding: .day, value: UITestLinks.daysAhead, to: .now) ?? .now
        #else
        .now
        #endif
    }

    static func publisher(center: NotificationCenter = .default) -> AnyPublisher<Notification, Never> {
        Publishers.MergeMany(notifications.map { center.publisher(for: $0) }).eraseToAnyPublisher()
    }

    /// The day Today shows after a refresh. With an editor, the editor saves
    /// what's typed to the old day first; if that save fails it stays on the
    /// old day, and so does Today (no text is lost or moved).
    @MainActor
    static func refresh(current: JournalDay, editor: TodayEditorModel?, now: Date, timeZone: TimeZone) -> JournalDay {
        let today = JournalDay(containing: now, timeZone: timeZone)
        guard today != current else { return current }
        guard let editor else { return today }
        editor.dayChanged(to: today)
        return editor.day
    }
}

/// PROBE: visible text that accessibility can't see, drawn three ways.
private struct ZZUnlabelled: View {
    var body: some View {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-zzHidden") {
            Text("Not labelled").font(GDFont.sectionLabel).foregroundStyle(GDColor.foreground).accessibilityHidden(true)
        } else if args.contains("-zzCanvas") {
            Canvas { context, size in
                context.draw(Text("Not labelled").font(.system(size: 17)).foregroundStyle(Color.black), at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
            .frame(width: 130, height: 44)
        } else if args.contains("-zzView") {
            ZZDrawn().frame(width: 130, height: 44)
        }
    }
}

private struct ZZDrawn: UIViewRepresentable {
    final class Drawn: UIView {
        override func draw(_ rect: CGRect) {
            ("Not labelled" as NSString).draw(at: CGPoint(x: 8, y: 11), withAttributes: [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: UIColor.black])
        }
    }
    func makeUIView(context: Context) -> Drawn {
        let view = Drawn()
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: Drawn, context: Context) {}
}
