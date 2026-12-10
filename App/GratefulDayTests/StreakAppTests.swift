import XCTest
import SwiftData
import NostrCore
import GratefulDayCore
@testable import GratefulDay

extension JournalRepository {
    /// The app's order in one call, for tests: pick after a save, then
    /// record just before showing.
    func celebrate(today: String) throws -> Int? {
        guard let m = try pickCelebration(today: today) else { return nil }
        try acknowledgeCelebration(m)
        return m
    }
}

/// P377: Prep's streak spec §4–§7 and §10 criteria 8–19, with Audit's
/// ack rules (b272db84): lazy marking per journal, hold then ack then show,
/// the import gate is an import that succeeded.
@MainActor
final class StreakAppTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let zone = TimeZone(identifier: "America/Chicago")!
    private let owner = String(repeating: "a", count: 64)
    private let other = String(repeating: "b", count: 64)

    override func setUp() async throws {
        let config = ModelConfiguration(schema: JournalStore.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: JournalStore.schema, configurations: config)
    }

    private func day(_ s: String) -> JournalDay { TodayEditorModel.parse(s, timeZone: zone)! }
    private func ds(_ i: Int) -> String { String(format: "2026-11-%02d", i) }

    private func insert(_ dateString: String, owner: String?, text: String = "x") throws {
        let d = day(dateString)
        let row = JournalEntry(dateString: dateString, dayOfYear: d.day.dayOfYear, publishedAt: d.day.publishedAt,
                               timeZoneID: zone.identifier, notesText: text, now: .now)
        row.ownerPubkey = owner
        context.insert(row)
        try context.save()
    }

    private func editor(_ repo: JournalRepository, _ date: String) -> TodayEditorModel {
        TodayEditorModel(repository: repo, day: day(date))
    }

    // MARK: Strip (criteria 8–11)

    func testStripStatesFollowTheSaves() throws {
        let repo = JournalRepository(context: context)
        let first = editor(repo, ds(1))
        XCTAssertEqual(first.streak?.total, 0, "empty journal: the strip is hidden")
        first.edit("one"); first.flush()
        XCTAssertEqual(first.streak, .init(current: 1, longest: 1, total: 1, todayDone: true))

        let next = editor(repo, ds(2))
        XCTAssertEqual(next.streak?.current, 1)
        XCTAssertEqual(next.streak?.todayDone, false)
        XCTAssertEqual(StreakCopy.secondary(next.streak!), "Write today to keep your streak")
        next.edit("two"); next.flush()
        XCTAssertEqual(next.streak?.current, 2)
        XCTAssertNil(StreakCopy.secondary(next.streak!), "done, no hint at 2")

        let gap = editor(repo, ds(5))
        XCTAssertEqual(gap.streak?.current, 0)
        XCTAssertEqual(StreakCopy.main(0), "0 day streak")
        XCTAssertEqual(StreakCopy.secondary(gap.streak!), "Write today to start a new streak")
    }

    func testDeletingTodayReturnsToNotDoneAndKeepsAcks() throws {
        let repo = JournalRepository(context: context)
        let model = editor(repo, ds(1))
        model.edit("one"); model.flush()
        model.presentHeldCelebration()
        XCTAssertEqual(model.celebration, 1)
        try model.deleteReflection()
        XCTAssertEqual(model.streak?.todayDone, false)
        XCTAssertTrue(try repo.flag("milestoneShown|guest|1"), "no ack is removed")
    }

    func testCopyAndVoiceOverLabels() {
        let done = Streak.Result(current: 12, longest: 12, total: 12, todayDone: true)
        XCTAssertEqual(StreakCopy.hint(done), "2 days to 14")
        XCTAssertEqual(StreakCopy.accessibilityLabel(done), "12 day streak. Done today. 2 days to 14.")
        XCTAssertEqual(StreakCopy.hint(.init(current: 13, longest: 13, total: 13, todayDone: true)), "1 day to 14")
        XCTAssertEqual(StreakCopy.accessibilityLabel(.init(current: 12, longest: 12, total: 12, todayDone: false)),
                       "12 day streak. Write today to keep your streak.")
        XCTAssertEqual(StreakCopy.accessibilityLabel(.init(current: 0, longest: 3, total: 3, todayDone: false)),
                       "0 day streak. Write today to start a new streak.")
        XCTAssertEqual(StreakCopy.longest(1), "Longest streak: 1 day")
        XCTAssertEqual(StreakCopy.longest(9), "Longest streak: 9 days")
        XCTAssertEqual(Set(StreakCopy.celebrations.keys), Set(Streak.milestones))
        XCTAssertEqual(StreakCopy.streakLineSpoken(30), "30 day streak", "no emoji read aloud")
    }

    // MARK: Celebrations (criteria 7, 12, 15–19)

    func testReachingSevenHoldsThenShowsOnce() throws {
        let repo = JournalRepository(context: context)
        for i in 1...6 { try insert(ds(i), owner: nil) }
        try JournalRepository(context: context).acknowledgeCelebration(1)
        let model = editor(repo, ds(7))  // first load marks 1…6 days: nothing to mark at 6
        model.edit("seventh"); model.flush()
        XCTAssertEqual(model.heldCelebration, 7)
        XCTAssertFalse(try repo.flag("streakMilestoneShown|guest|7"), "held, not recorded")
        model.presentHeldCelebration()
        XCTAssertEqual(model.celebration, 7)
        XCTAssertTrue(try repo.flag("streakMilestoneShown|guest|7"))
        model.dismissCelebration()
        try model.deleteReflection()
        model.edit("seventh again"); model.flush()
        XCTAssertNil(model.heldCelebration, "shown once")
    }

    func testHighestPendingShowsAndLowerAreRecorded() throws {
        let repo = JournalRepository(context: context)
        for i in 1...29 { try insert(ds(i), owner: nil) }
        // A journal that skipped the first-use marking (simulates the case
        // web covers: nothing celebrated, current 30).
        try repo.setFlag("streakMarked|guest")
        try insert(ds(30), owner: nil)
        XCTAssertEqual(try repo.celebrate(today: ds(30)), 30)
        for m in [7, 14, 30] { XCTAssertTrue(try repo.flag("streakMilestoneShown|guest|\(m)")) }
    }

    /// Spec §6 / Audit M4 L2 (Chief P382): when recording the celebration
    /// fails, no sheet shows and nothing is left held; the next save that
    /// still qualifies picks it again.
    func testFailedAckWriteShowsNoSheet() throws {
        struct WriteFailed: Error {}
        let repo = JournalRepository(context: context)
        var attempts: [Int] = []
        let model = TodayEditorModel(repository: repo, day: day(ds(1)),
                                     acknowledge: { attempts.append($0); throw WriteFailed() })
        model.edit("first"); model.flush()
        XCTAssertEqual(model.heldCelebration, 1)
        model.presentHeldCelebration()
        XCTAssertEqual(attempts, [1], "the write was tried")
        XCTAssertNil(model.celebration, "a failed write shows no sheet")
        XCTAssertNil(model.heldCelebration)
        XCTAssertFalse(try repo.flag("milestoneShown|guest|1"), "nothing recorded")
        model.edit("first, again"); model.flush()
        XCTAssertEqual(model.heldCelebration, 1, "picked again on the next save")
    }

    /// AC 15b: an account switch while a sheet is held shows nothing for the
    /// new account, and records nothing for the old one.
    func testAccountSwitchDropsTheHeldSheet() throws {
        for id in [owner, other] {
            try JournalRepository(context: context, activeOwner: id).markPassedMilestonesSeen(importSucceeded: true, today: ds(1))
        }
        let a = editor(JournalRepository(context: context, activeOwner: owner), ds(1))
        a.edit("first"); a.flush()
        XCTAssertEqual(a.heldCelebration, 1)
        // TodayView builds a new model for the new account.
        let b = editor(JournalRepository(context: context, activeOwner: other), ds(1))
        XCTAssertNil(b.heldCelebration)
        XCTAssertFalse(try JournalRepository(context: context, activeOwner: owner).flag("milestoneShown|\(owner)|1"))
    }

    /// AC 15c: a kill while held loses nothing; the next save picks it again.
    func testKillWhileHeldPicksAgainOnTheNextSave() throws {
        let repo = JournalRepository(context: context)
        let killed = editor(repo, ds(1))
        killed.edit("first"); killed.flush()
        XCTAssertEqual(killed.heldCelebration, 1)
        let relaunched = editor(repo, ds(1))
        relaunched.edit("first, edited"); relaunched.flush()
        XCTAssertEqual(relaunched.heldCelebration, 1)
    }

    func testDayChangeDropsTheHeldSheet() throws {
        var clock = day(ds(1)).start.addingTimeInterval(3600)
        let model = TodayEditorModel(repository: JournalRepository(context: context), day: day(ds(1)), now: { clock })
        model.edit("first"); model.flush()
        XCTAssertEqual(model.heldCelebration, 1)
        clock = day(ds(2)).start.addingTimeInterval(3600)
        model.dayChanged(to: day(ds(2)))
        XCTAssertNil(model.heldCelebration)
        XCTAssertEqual(model.streak?.current, 1, "yesterday counts until today is missed")
    }

    /// AC 19: an account celebrates nothing until an import has succeeded.
    func testNoCelebrationBeforeTheFirstImportSucceeds() throws {
        let repo = JournalRepository(context: context, activeOwner: owner)
        let model = editor(repo, ds(1))
        model.edit("first, offline"); model.flush()
        XCTAssertNil(model.heldCelebration, "no import yet")
        XCTAssertFalse(try repo.flag("milestoneShown|\(owner)|1"), "nothing recorded either")
        try repo.markPassedMilestonesSeen(importSucceeded: true, today: ds(1))
        XCTAssertTrue(try repo.flag("milestoneShown|\(owner)|1"), "the post-import marking settles it")
        model.edit("first, online"); model.flush()
        XCTAssertNil(model.heldCelebration)
    }

    /// AC 14: a 40-day streak on the account, imported to a new iPhone.
    func testNewDeviceWithFortyDaysShowsNothingUntilFifty() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let start = day("2026-10-01").start.addingTimeInterval(43_200)
        let dates = (0..<40).map { CalendarModel.dateString(cal.date(byAdding: .day, value: $0, to: start)!, cal) }
        for d in dates { try insert(d, owner: owner) }
        let today = CalendarModel.dateString(cal.date(byAdding: .day, value: 40, to: start)!, cal)
        let repo = JournalRepository(context: context, activeOwner: owner)
        try repo.markPassedMilestonesSeen(importSucceeded: true, today: today)
        let model = editor(repo, today)
        XCTAssertEqual(model.streak?.current, 40)
        XCTAssertEqual(StreakCopy.secondary(model.streak!), "Write today to keep your streak")
        model.edit("41"); model.flush()
        XCTAssertEqual(model.streak?.current, 41)
        XCTAssertNil(model.heldCelebration)
        for i in 41...49 { try insert(CalendarModel.dateString(cal.date(byAdding: .day, value: i, to: start)!, cal), owner: owner) }
        let day50 = CalendarModel.dateString(cal.date(byAdding: .day, value: 49, to: start)!, cal)
        XCTAssertEqual(try repo.pickCelebration(today: day50), 50)
    }

    /// AC 15/15a: upgrade. Each journal is marked silently the first time
    /// its streak is read, including an account that wasn't active then.
    func testUpgradeMarksEachJournalOnFirstUse() throws {
        for i in 1...9 { try insert(ds(i), owner: other) }
        try JournalRepository(context: context, activeOwner: other).setFlag(JournalRepository.importDoneFlag(other))
        // Account "other" was signed out during the upgrade; now it's active.
        let repo = JournalRepository(context: context, activeOwner: other)
        let model = editor(repo, ds(10))
        model.edit("tenth"); model.flush()
        XCTAssertNil(model.heldCelebration, "7 was passed before this build: no surprise sheet")
        XCTAssertTrue(try repo.flag("streakMilestoneShown|\(other)|7"))
    }

    /// AC 16: another account's rows never change the active streak.
    func testOtherAccountRowsNeverCount() throws {
        for i in 1...9 { try insert(ds(i), owner: other) }
        try insert(ds(10), owner: owner)
        let r = try JournalRepository(context: context, activeOwner: owner).streak(today: ds(10))
        XCTAssertEqual(r, .init(current: 1, longest: 1, total: 1, todayDone: true))
    }

    /// Prep R2–R4: guest days and blocked days count; empty rows don't.
    func testDaySetMatchesTheCalendar() throws {
        try insert(ds(1), owner: nil)
        try insert(ds(2), owner: owner)
        try insert(ds(3), owner: owner, text: "")
        let blocked = JournalEntry(dateString: ds(4), dayOfYear: day(ds(4)).day.dayOfYear,
                                   publishedAt: day(ds(4)).day.publishedAt, timeZoneID: zone.identifier,
                                   notesText: "", now: .now)
        blocked.ownerPubkey = owner
        blocked.syncStateRaw = SyncState.blocked.rawValue
        context.insert(blocked)
        try context.save()
        let repo = JournalRepository(context: context, activeOwner: owner)
        XCTAssertEqual(try repo.streakDates(), [ds(1), ds(2), ds(4)])
        XCTAssertEqual(try repo.streakDates(), try repo.reflectionDates(from: ds(1), through: ds(30)))
    }

    // MARK: Calendar (spec §5, criterion 18)

    func testCalendarShowsLongestAndMovesWithToday() throws {
        for i in [1, 2, 3, 10] { try insert(ds(i), owner: nil) }
        var today = day(ds(10))
        let model = CalendarModel(repository: JournalRepository(context: context), today: { today })
        XCTAssertEqual(model.longestStreak, 3)
        XCTAssertEqual(model.grid.compactMap { $0 }.first { $0.isToday }?.dateString, ds(10))
        today = day(ds(11))
        let before = model.loads
        model.load()  // what the day-change notification does
        XCTAssertGreaterThan(model.loads, before, "the grid redraws even though no set changed")
        XCTAssertEqual(model.grid.compactMap { $0 }.first { $0.isToday }?.dateString, ds(11))
    }
}
