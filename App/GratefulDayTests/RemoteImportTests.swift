import XCTest
import SwiftData
import NostrCore
import GratefulDayCore
@testable import GratefulDay

/// M5b-1 importer: owner rows only, archive before take-remote, conflicts,
/// blocked days, deletions (interop r5.1 §0.1 5a, §4; P17; P22).
@MainActor
final class RemoteImportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let zone = TimeZone(identifier: "America/Chicago")!
    private let owner = String(repeating: "b", count: 64)
    private let other = String(repeating: "a", count: 64)

    override func setUp() async throws {
        let config = ModelConfiguration(schema: JournalStore.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: JournalStore.schema, configurations: config)
    }

    private func importer() -> RemoteImporter { RemoteImporter(context: context, owner: owner) }
    private func dummyEvent() -> NostrEvent { NostrEvent(id: "x", pubkey: owner, createdAt: 1, kind: 36669, tags: [], content: "", sig: "") }
    private func entry(_ text: String, id: String = UUID().uuidString, at: Int = 100) -> RemoteDay {
        .entry(text: text, isPrivate: true, eventId: id, createdAt: at, event: dummyEvent())
    }
    private func row(owner o: String?, _ date: String) throws -> JournalEntry? {
        let key: String? = JournalEntry.key(owner: o, dateString: date)
        return try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.entryKey == key })).first
    }
    private func insert(_ text: String, on date: String, owner o: String?, state: SyncState = .localOnly, remoteId: String? = nil) throws {
        let d = TodayEditorModel.parse(date, timeZone: zone)!
        let r = JournalEntry(dateString: date, dayOfYear: d.day.dayOfYear, publishedAt: d.day.publishedAt,
                             timeZoneID: zone.identifier, notesText: text, now: .now, ownerPubkey: o)
        r.syncStateRaw = state.rawValue
        r.remoteEventID = remoteId
        context.insert(r)
        try context.save()
    }
    private func archive() throws -> [EarlierVersion] { try context.fetch(FetchDescriptor<EarlierVersion>()) }

    func testImportsNewRemoteDayAsOwnerRow() throws {
        try importer().apply(["2026-11-20": entry("from web")], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.notesText, "from web")
        XCTAssertEqual(r.syncState, .synced)
    }

    func testBFetchForDateOwnedByANeverOverwrites() throws {
        try insert("A's reflection", on: "2026-11-20", owner: other, state: .synced, remoteId: "a1")
        try importer().apply(["2026-11-20": entry("B's reflection")], zone: zone)
        XCTAssertEqual(try row(owner: other, "2026-11-20")?.notesText, "A's reflection", "A's row untouched")
        XCTAssertEqual(try row(owner: owner, "2026-11-20")?.notesText, "B's reflection", "B gets its own row")
        XCTAssertTrue(try archive().isEmpty, "nothing of A's was replaced or archived")
    }

    func testGuestRowSameDateUntouchedByImport() throws {
        try insert("written as guest", on: "2026-11-21", owner: nil)
        try importer().apply(["2026-11-21": entry("remote")], zone: zone)
        XCTAssertEqual(try row(owner: nil, "2026-11-21")?.notesText, "written as guest")
        XCTAssertEqual(try row(owner: owner, "2026-11-21")?.notesText, "remote")
    }

    func testTakeRemoteArchivesReplacedLocalText() throws {
        try insert("old synced", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": entry("newer from web", id: "v2", at: 200)], zone: zone)
        XCTAssertEqual(try row(owner: owner, "2026-11-20")?.notesText, "newer from web")
        let kept = try archive()
        XCTAssertEqual(kept.map(\.notesText), ["old synced"], "archived before replacing")
        XCTAssertEqual(kept.first?.ownerPubkey, owner)
    }

    func testTakeRemoteSurfacesSelfPublishedVersionWhenNotesWereLost() throws {
        try insert("my note\n\nsecond", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": entry("someone else's text", id: "v2")], zone: zone)
        XCTAssertEqual(try archive().first?.surfaced, true)
        XCTAssertEqual(try JournalRepository(context: context, activeOwner: owner).surfacedEarlierVersions().count, 1)
    }

    func testTakeRemoteArchivesSilentlyWhenEveryNoteSurvives() throws {
        try insert("my note", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": entry("my note\n\nadded on web", id: "v2")], zone: zone)
        XCTAssertEqual(try archive().first?.surfaced, false)
    }

    /// P22 Set aside: replaced versions only (conflict copies excluded),
    /// this account only; dismissing hides the Today line, deletes nothing.
    func testSetAsideListsReplacedVersionsAndDismissNeverDeletes() throws {
        try insert("my note\n\nsecond", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try insert("pending", on: "2026-11-19", owner: owner, state: .localOnly, remoteId: "w1")
        try importer().apply(["2026-11-20": entry("replaced on web", id: "v2"),
                              "2026-11-19": entry("conflicting", id: "w2")], zone: zone)
        let repo = JournalRepository(context: context, activeOwner: owner)
        let listed = try repo.setAsideVersions()
        XCTAssertEqual(listed.map(\.dateString), ["2026-11-20"], "the conflict copy isn't a replacement")
        XCTAssertTrue(try JournalRepository(context: context, activeOwner: other).setAsideVersions().isEmpty, "another account sees nothing")
        try repo.dismissEarlierVersions(listed.map(\.id))
        XCTAssertTrue(try repo.surfacedEarlierVersions().isEmpty, "the Today line is gone")
        XCTAssertEqual(try repo.setAsideVersions().map(\.notesText), ["my note\n\nsecond"], "still in Set aside")
        XCTAssertEqual(try archive().count, 2, "nothing deleted")
    }

    /// Chief P25: the "On this iPhone only" label, decided per day.
    func testLocalOnlyLabelPerDay() throws {
        let repo = JournalRepository(context: context, activeOwner: owner)
        try importer().apply(["2026-11-20": entry("from web", id: "v1"),
                              "2026-11-19": entry("also from web", id: "w1")], zone: zone)
        XCTAssertFalse(repo.showsLocalOnlyLabel("2026-11-20"), "imported and unchanged: no label")

        try repo.save(text: "edited here", for: TodayEditorModel.parse("2026-11-19", timeZone: zone)!)
        XCTAssertTrue(repo.showsLocalOnlyLabel("2026-11-19"), "edited after import: only here")

        try repo.save(text: "new here", for: TodayEditorModel.parse("2026-11-18", timeZone: zone)!)
        XCTAssertTrue(repo.showsLocalOnlyLabel("2026-11-18"), "written here: only here")
        XCTAssertTrue(repo.showsLocalOnlyLabel("2026-11-17"), "no row yet: only here")

        XCTAssertTrue(JournalRepository(context: context).showsLocalOnlyLabel("2026-11-20"), "guests unchanged")
    }

    func testReplacedLineCopy() {
        XCTAssertEqual(SyncCopy.replaced(dates: ["2026-11-20"]).hasPrefix("Your reflection from "), true)
        XCTAssertTrue(SyncCopy.replaced(dates: ["2026-11-20"]).hasSuffix(" was replaced by a version saved elsewhere. Your earlier text is in Set aside."))
        XCTAssertEqual(SyncCopy.replaced(dates: ["2026-11-19", "2026-11-20"]),
                       "2 reflections were replaced by versions saved elsewhere. Your earlier text is in Set aside.")
        XCTAssertTrue(SyncCopy.monthDay("2026-11-20").contains("20"), "the day isn't shifted by time zone")
        XCTAssertEqual(SyncCopy.monthDay("not a date"), "not a date")
    }

    func testUnbasedRemoteVersionWithPendingEditsIsConflict() throws {
        try insert("edited here", on: "2026-11-20", owner: owner, state: .localOnly, remoteId: "v1")
        try importer().apply(["2026-11-20": entry("edited on web", id: "v2")], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.notesText, "edited here", "local text kept")
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(try archive().map(\.notesText), ["edited on web"], "remote text kept aside")
    }

    /// G3: the account's version has the same text but was made private
    /// elsewhere. The row takes the text as synced, and the privacy with it.
    func testSameTextMadePrivateElsewhereMakesAPendingPublicDayPrivate() throws {
        for (here, account, after) in [(false, true, true), (true, true, true), (false, false, false),
                                       // Never more public without the person asking (rule 9 is for later).
                                       (true, false, true)] {
            let date = "2026-11-20"
            try insert("A", on: date, owner: owner, state: .localOnly, remoteId: "v1")
            let r = try XCTUnwrap(row(owner: owner, date))
            r.isPrivate = here
            try importer().apply([date: .entry(text: "A", isPrivate: account, eventId: "v2", createdAt: 200, event: dummyEvent())], zone: zone)
            XCTAssertEqual(r.syncState, .synced)
            XCTAssertEqual(r.remoteEventID, "v2")
            XCTAssertEqual(r.isPrivate, after, "private here: \(here), in the account: \(account)")
            context.delete(r)
            try context.save()
        }
    }

    /// Audit M1: the same conflicting version on every pass is archived once.
    func testConflictReimportedTwiceArchivesOnce() throws {
        try insert("edited here", on: "2026-11-20", owner: owner, state: .localOnly, remoteId: "v1")
        let days: [String: RemoteDay] = ["2026-11-20": entry("edited on web", id: "v2", at: 200)]
        try importer().apply(days, zone: zone)
        let second = try importer().apply(days, zone: zone)
        XCTAssertEqual(try archive().count, 1)
        XCTAssertEqual(second.conflicts, 0, "nothing new the second time")
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.remoteEventID, "v1", "the base is kept for M5b-2's check")
    }

    /// Audit L2 / Chief P27: an unreadable version against pending edits is
    /// a conflict, never clean; the local text is archived first, once.
    func testBlockedVersionAgainstPendingEditsIsConflict() throws {
        try insert("unsent edit", on: "2026-11-20", owner: owner, state: .localOnly, remoteId: "v1")
        let days: [String: RemoteDay] = ["2026-11-20": .blocked(eventId: "v2", createdAt: 300)]
        try importer().apply(days, zone: zone)
        try importer().apply(days, zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.notesText, "unsent edit")
        XCTAssertEqual(r.remoteEventID, "v1", "base kept")
        XCTAssertEqual(try archive().map(\.notesText), ["unsent edit"], "archived first, once")
        XCTAssertEqual(try archive().first?.reason, .localInConflict)
        let repo = JournalRepository(context: context, activeOwner: owner)
        XCTAssertTrue(repo.showsLocalOnlyLabel("2026-11-20"), "never looks clean")
        XCTAssertTrue(try repo.setAsideVersions().isEmpty, "not a replacement")
    }

    /// Audit M2: a blocked day with no local text is marked in the calendar.
    func testBlockedDayWithoutLocalTextIsMarkedInCalendar() throws {
        try importer().apply(["2026-11-20": .blocked(eventId: "v1", createdAt: 300)], zone: zone)
        let repo = JournalRepository(context: context, activeOwner: owner)
        XCTAssertTrue(try repo.reflectionDates(from: "2026-11-01", through: "2026-11-30").contains("2026-11-20"))
        XCTAssertTrue(try repo.isBlocked("2026-11-20"), "the day view shows the blocked line")
        XCTAssertTrue(try JournalRepository(context: context).reflectionDates(from: "2026-11-01", through: "2026-11-30").isEmpty,
                      "guests don't see the account's blocked day")
    }

    func testUndecryptableDayIsBlockedAndReadOnly() throws {
        try insert("local copy", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": .blocked(eventId: "v2", createdAt: 300)], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.notesText, "local copy", "never emptied")
        XCTAssertEqual(r.syncState, .blocked)
        let repo = JournalRepository(context: context, activeOwner: owner)
        XCTAssertThrowsError(try repo.save(text: "overwrite", for: TodayEditorModel.parse("2026-11-20", timeZone: zone)!))
        XCTAssertTrue(try repo.isBlocked("2026-11-20"))
    }

    func testRemoteDeleteTombstonesAndArchives() throws {
        try insert("to go", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": .deleted(at: 500)], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertNotNil(r.deletedAt)
        XCTAssertEqual(try archive().map(\.notesText), ["to go"])
    }

    func testRemoteDeleteAgainstPendingEditIsConflict() throws {
        try insert("unsent edit", on: "2026-11-20", owner: owner, state: .localOnly, remoteId: "v1")
        try importer().apply(["2026-11-20": .deleted(at: 500)], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertNil(r.deletedAt)
        XCTAssertEqual(r.notesText, "unsent edit")
        XCTAssertEqual(r.syncState, .conflict)
    }

    /// D5 (Phase 1 simulator, B, kind 5 c9e816d2): another device deletes
    /// a synced day, this iPhone applies the deletion, and the person writes
    /// on that day again. The same deletion is met on every later pass; it
    /// must count as the base the revive is signed after, not as a remote
    /// delete against pending edits. At 10ae4d6 the row became a conflict
    /// and the revive was never signed.
    func testRewritingADayAfterApplyingItsRemoteDeletionIsNotAConflict() throws {
        try insert("to go", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        let deletion = RemoteDay.deleted(at: 500, by: ["k5"])
        try importer().apply(["2026-11-20": deletion], zone: zone)
        XCTAssertNotNil(try row(owner: owner, "2026-11-20")?.deletedAt, "the deletion applied")
        try JournalRepository(context: context, activeOwner: owner)
            .save(text: "written again", for: TodayEditorModel.parse("2026-11-20", timeZone: zone)!)
        // The next pass meets the same deletion again.
        try importer().apply(["2026-11-20": deletion], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.syncState, .localOnly, "a pending revive, signed next, not a conflict")
        XCTAssertNil(r.deletedAt)
        XCTAssertEqual(r.notesText, "written again")
        XCTAssertEqual(r.remoteEventID, "k5", "based on the deletion it already applied")
        XCTAssertEqual(r.remoteCreatedAt, 500)
    }

    /// D5's guard: a NEWER deletion from another device, met after the
    /// person wrote again, still makes the day a conflict (§4.2).
    func testANewerRemoteDeletionAfterRewritingIsStillAConflict() throws {
        try insert("to go", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try importer().apply(["2026-11-20": .deleted(at: 500, by: ["k5"])], zone: zone)
        try JournalRepository(context: context, activeOwner: owner)
            .save(text: "written again", for: TodayEditorModel.parse("2026-11-20", timeZone: zone)!)
        try importer().apply(["2026-11-20": .deleted(at: 900, by: ["k5b"])], zone: zone)
        let r = try XCTUnwrap(row(owner: owner, "2026-11-20"))
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.notesText, "written again")
    }

    func testEditAfterSyncBecomesPendingEdit() throws {
        try insert("synced", on: "2026-11-20", owner: owner, state: .synced, remoteId: "v1")
        try JournalRepository(context: context, activeOwner: owner).save(text: "edited", for: TodayEditorModel.parse("2026-11-20", timeZone: zone)!)
        XCTAssertEqual(try row(owner: owner, "2026-11-20")?.syncState, .localOnly)
    }

    func testEarlierVersionsOfOtherAccountsAreNotShown() throws {
        context.insert(EarlierVersion(ownerPubkey: other, dateString: "2026-11-20", notesText: "A's", reason: .replacedByRemote,
                                      eventId: nil, surfaced: true, now: .now))
        try context.save()
        XCTAssertTrue(try JournalRepository(context: context, activeOwner: owner).surfacedEarlierVersions().isEmpty)
    }
}

/// V4 (M5a-built fixture) -> V5.
@MainActor
final class V5MigrationTests: XCTestCase {
    func testV4StoreMigratesToV5() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "v4-journal", withExtension: "store"))
        let location = StoreLocation(directory: root.appendingPathComponent("Store", isDirectory: true))
        try FileManager.default.createDirectory(at: location.directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: location.storeURL)
        let store = JournalStore(location: location, defaults: UserDefaults(suiteName: "v5-\(UUID().uuidString)")!)
        store.openIfPossible(protectedDataAvailable: true)
        let ctx = try XCTUnwrap(store.container, "\(store.state)").mainContext
        let rows = try ctx.fetch(FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.dateString)]))
        XCTAssertEqual(rows.map(\.notesText), ["Guest note", "Owned note"])
        XCTAssertEqual(rows.map(\.ownerPubkey), [nil, String(repeating: "a", count: 64)])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<AccountMarker>()).first?.state, .signedOut)
        XCTAssertTrue(try ctx.fetch(FetchDescriptor<EarlierVersion>()).isEmpty)
        XCTAssertTrue(try JournalRepository(context: ctx).flag(JournalFlag.reminderOfferShown))
    }
}
