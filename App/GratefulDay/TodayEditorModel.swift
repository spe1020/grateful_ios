import Foundation
import Observation
import GratefulDayCore

/// The state behind Today's editor: which day it writes to, what has been
/// typed, and saving.
///
/// - **Saves as you type.** A change is saved at most `saveDelay` (0.5 s)
///   after the first edit that isn't saved yet, even while typing goes on,
///   and immediately when the app leaves the foreground, the device is about
///   to lock, or the day changes. So at most the last 0.5 s of typing is
///   unsaved if the app is killed (D8, Chief P208). A kill gives no notice,
///   so this timer is the only save before one: it must never wait for a
///   pause in typing.
/// - **A failed save never loses text** (M2 #5, Audit M2 I1): `DraftBuffer`
///   keeps it and shows the message; the next change, foregrounding or unlock
///   retries.
/// - **A failed read is never an empty day:** the editor shows `.readFailed`
///   with a retry and accepts no typing, so nothing can overwrite the entry.
/// - **Midnight:** the text stays with the day it was started on; it's saved
///   to that day before Today moves to the new date.
@MainActor
@Observable
final class TodayEditorModel {
    enum LoadState: Equatable { case loading, ready, readFailed, blocked }

    static let saveDelay: Duration = ProcessInfo.processInfo.arguments.contains("-zzSlowSave") ? .seconds(5) : .milliseconds(500) // PROBE
    /// NIP-44 v2's plaintext cap, applied to every entry (`DailyEntry`).
    static let maxBytes = DailyEntry.maxContentBytes
    /// From here on, the calm "nearly full" note shows.
    static let nearlyFullBytes = 60_000
    static let nearlyFullMessage = "This day's reflection is nearly full."
    static let welcomeBackMessage = "Welcome back."
    /// Days since the last reflection at which "Welcome back." shows: two or
    /// more whole days without one in between.
    static let welcomeBackGap = 3

    private(set) var day: JournalDay
    private(set) var loadState: LoadState = .loading
    private(set) var showWelcomeBack = false
    private(set) var draft: DraftBuffer!
    private(set) var hasUnsavedChanges = false
    /// The writing streak for this journal, as of `day` (P377). Nil until
    /// read, and after a failed read: the strip is then hidden.
    private(set) var streak: Streak.Result?
    /// A celebration a save reached, held in memory only and not yet
    /// recorded (spec §6): dropped with this model on an account switch, and
    /// on a day change.
    private(set) var heldCelebration: Int?
    /// The celebration being shown; recorded as shown before it was set.
    private(set) var celebration: Int?
    /// The one-time reminder offer, after the 2nd saved reflection (M4).
    private(set) var showReminderOffer = false
    /// Bumped when an edit is refused at the cap; the editor view reads it.
    private(set) var refusedEdits = 0

    private let repository: JournalRepository
    private let now: () -> Date
    private var pendingSave: Task<Void, Never>?
    private let sleep: @MainActor (Duration) async throws -> Void
    private let acknowledge: ((Int) throws -> Void)?

    /// `save` replaces the repository write; tests use it to inject failures.
    /// `acknowledge` replaces recording a celebration as shown (the same).
    /// `sleep` replaces the save timer's wait; tests use it to control time.
    init(repository: JournalRepository, day: JournalDay, now: @escaping () -> Date = { .now },
         save: ((String, JournalDay) throws -> Void)? = nil,
         acknowledge: ((Int) throws -> Void)? = nil,
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.repository = repository
        self.day = day
        self.now = now
        self.sleep = sleep
        self.acknowledge = acknowledge
        self.draft = DraftBuffer { [unowned self] text in
            if let save {
                try save(text, self.day)
            } else {
                try self.repository.save(text: text, for: self.day, now: self.now())
            }
        }
        load()
    }

    var text: String { draft.text }
    var saveError: String? { draft.saveError }
    var isEditable: Bool { loadState == .ready }
    var hasReflection: Bool { !EntryNotes.normalize(draft.text).isEmpty }
    var byteCount: Int { EntryNotes.normalize(draft.text).utf8.count }
    var isNearlyFull: Bool { byteCount >= Self.nearlyFullBytes }

    /// (Re)read the day's entry. On failure, nothing is shown as empty and
    /// typing is disabled until a retry succeeds.
    func load() {
        do {
            if try repository.isBlocked(day.dateString) {
                // The relay version can't be read: show this iPhone's copy,
                // read-only, never empty and never written over (interop §0).
                draft.text = try repository.entry(for: day.dateString)?.notesText ?? ""
                hasUnsavedChanges = false
                loadState = .blocked
                refreshStreak()
                return
            }
            draft.text = try repository.text(for: day)
            hasUnsavedChanges = false
            let previous = try repository.latestReflectionDate(before: day.dateString)
            showWelcomeBack = draft.text.isEmpty && Self.isWelcomeBack(lastReflection: previous, today: day)
            loadState = .ready
            refreshStreak()
        } catch let error {
            loadState = .readFailed
            StorageLog.error("Reading today's entry failed", error: error)
        }
    }

    /// Apply an edit from the text field. Returns false when the edit is
    /// refused because it would pass the length cap; the text is then left
    /// as it was (nothing typed is cut on save).
    @discardableResult
    func edit(_ newText: String) -> Bool {
        guard isEditable else { return false }
        guard newText != draft.text else { return true }
        guard EntryNotes.normalize(newText).utf8.count <= Self.maxBytes else {
            // Make the editor redraw from the kept text, so it drops the
            // refused characters instead of showing text that won't be saved
            // (Audit M3a L2). Re-assigning the same text wouldn't notify:
            // Observation skips equal values.
            refusedEdits += 1
            return false
        }
        draft.text = newText
        hasUnsavedChanges = true
        scheduleSave()
        if ProcessInfo.processInfo.arguments.contains("-zzLateTyping"), newText == "Grateful for the morning " { // PROBE
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.edit("Grateful for the morning light")
            }
        }
        return true
    }

    /// S13: the warning for the current text, or nil when it holds no key.
    func keyFinding(ownerPubkey: String?) -> SecretKeyGuard.Finding? {
        SecretKeyGuard.finding(in: draft.text, ownerPubkey: ownerPubkey)
    }

    /// S13 "Remove it": deletes every detected key and leaves the rest of
    /// the text exactly as it was. Saved like any other edit.
    @discardableResult
    func removeKeys(ownerPubkey: String?) -> Bool {
        edit(SecretKeyGuard.removingKeys(from: draft.text, ownerPubkey: ownerPubkey))
    }

    /// Save now (leaving the foreground, locking, midnight). Returns whether
    /// everything typed is on disk.
    ///
    /// A save that is waiting is cancelled only once the text is on disk
    /// (D8, P208): if this returns early or the write fails, the waiting save
    /// still runs. Nothing new is armed here, so a day that can't be written
    /// doesn't retry in a loop (Audit a290daa9); the next edit, foreground or
    /// unlock retries, as before.
    @discardableResult
    func flush() -> Bool {
        guard hasUnsavedChanges else {
            cancelPendingSave()
            return true
        }
        guard isEditable, draft.commit() else { return false }
        cancelPendingSave()
        hasUnsavedChanges = false
        refreshStreak()
        checkCelebration()
        checkReminderOffer()
        return true
    }

    private func cancelPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
    }

    /// Today has moved to `newDay` (midnight, or returning after days away).
    /// The current text is saved to the day it was written on first. If that
    /// save fails, the editor stays on the old day, so the text is never
    /// attached to the wrong date or dropped.
    func dayChanged(to newDay: JournalDay) {
        guard newDay != day else { return }
        guard flush() else { return }
        day = newDay
        loadState = .loading
        heldCelebration = nil
        load()
    }

    /// After a relay read imported changes: reload unless the person has
    /// unsaved typing (which always wins locally; M5b-2 handles the rest).
    func reloadIfClean() {
        guard !hasUnsavedChanges else {
            refreshStreak()
            return
        }
        load()
    }

    /// After a phone unlock: if the read had failed (for example the day
    /// changed while the files were protected), read again (Audit M3a L1).
    func retryIfReadFailed() {
        if loadState == .readFailed { load() }
    }

    func dismissReminderOffer() { showReminderOffer = false }

    /// Offer the reminder once, when the total first reaches 2. The "shown"
    /// flag is recorded in the journal store when the offer appears.
    private func checkReminderOffer() {
        guard hasReflection,
              let total = try? repository.totalReflectionCount(), total >= 2,
              let shown = try? repository.flag(JournalFlag.reminderOfferShown), !shown
        else { return }
        // Show it only once the "shown" fact is saved, so a failed save can't
        // make it appear again later (Audit M4 L2).
        do {
            try repository.setFlag(JournalFlag.reminderOfferShown, now: now())
        } catch {
            StorageLog.error("Recording the reminder offer failed", error: error)
            return
        }
        showReminderOffer = true
    }

    /// Read the streak again. The first time for this journal in the streak
    /// build, everything already passed is recorded as shown, before any
    /// save is checked (spec §7).
    func refreshStreak() {
        do {
            try repository.markPassedOnFirstUseOnce(today: day.dateString, now: now())
            streak = try repository.streak(today: day.dateString)
        } catch {
            streak = nil
            StorageLog.error("Reading the streak failed", error: error)
        }
    }

    /// After a save: hold the celebration it reached, if any. Nothing is
    /// recorded until it is about to show.
    private func checkCelebration() {
        guard hasReflection, let picked = try? repository.pickCelebration(today: day.dateString) else { return }
        heldCelebration = picked
    }

    /// Today is visible with the editor unfocused and nothing else on top:
    /// record the held celebration, and show it only if that saved (Audit
    /// M4 L2). A failed write keeps nothing held; the next save picks again.
    func presentHeldCelebration() {
        guard let held = heldCelebration, celebration == nil else { return }
        heldCelebration = nil
        do {
            if let acknowledge {
                try acknowledge(held)
            } else {
                try repository.acknowledgeCelebration(held, now: now())
            }
        } catch {
            StorageLog.error("Recording a celebration failed", error: error)
            return
        }
        celebration = held
    }

    func dismissCelebration() { celebration = nil }

    /// Delete the day's reflection (after the user confirmed).
    func deleteReflection() throws {
        cancelPendingSave()
        try repository.delete(day, now: now())
        draft.text = ""
        hasUnsavedChanges = false
        heldCelebration = nil
        refreshStreak()
    }

    /// Arm the save timer for the first unsaved edit. Later edits don't
    /// restart it: restarting on every keystroke meant nothing was saved
    /// until typing paused, so a kill during steady typing, or a main-thread
    /// stall past the delay, lost everything typed (D8).
    private func scheduleSave() {
        guard pendingSave == nil else { return }
        let sleep = sleep
        pendingSave = Task { [weak self] in
            try? await sleep(Self.saveDelay)
            guard !Task.isCancelled, let self else { return }
            self.pendingSave = nil
            self.flush()
        }
    }

    static func isWelcomeBack(lastReflection: String?, today: JournalDay) -> Bool {
        guard let lastReflection, let last = parse(lastReflection, timeZone: today.timeZone) else { return false }
        return last.days(until: today) >= welcomeBackGap
    }

    /// A `YYYY-MM-DD` date as a `JournalDay` in `timeZone`.
    static func parse(_ dateString: String, timeZone: TimeZone) -> JournalDay? {
        let parts = dateString.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        guard let date = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return nil }
        return JournalDay(containing: date, timeZone: timeZone)
    }
}
