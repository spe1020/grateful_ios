import XCTest
import SwiftData
import NostrCore
import GratefulDayCore
@testable import GratefulDay

/// M5b-2 slice 2: the publish pass end to end against fake relays (M5b plan
/// r2, r2.1, P22; interop r5.1 §0.1; Seth 5c471a7e, 3f1c5fd4; Audit A2, M3a
/// I4; Chief P29). Test-plan rows are named in each test's comment.
@MainActor
final class PublishPassTests: XCTestCase {
    private let secret = try! NostrKeys.generatePrivateKey()
    private let otherSecret = try! NostrKeys.generatePrivateKey()
    private var owner: String { KeyVault.pubkeyHex(for: secret)! }
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let zone = TimeZone(identifier: "America/Chicago")!

    override func setUp() async throws {
        let config = ModelConfiguration(schema: JournalStore.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: JournalStore.schema, configurations: config)
    }

    // MARK: - Helpers

    private func day(_ date: String) -> DailyEntry.Day {
        let p = date.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return DailyEntry.Day(containing: cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))!, timeZone: zone)
    }

    private func remote(_ date: String, _ text: String, at: Int, key: Data? = nil) throws -> NostrEvent {
        let k = key ?? secret
        return try DailyEntry.privateTemplate(day: day(date), notes: [text], privateKey: k).signed(privateKey: k, createdAt: at)
    }

    /// An owner row, optionally based on a relay version (then `.synced`).
    @discardableResult
    private func entry(_ date: String, _ text: String, base: NostrEvent? = nil, owner o: String? = nil) throws -> JournalEntry {
        let d = day(date)
        let row = JournalEntry(dateString: d.dateString, dayOfYear: d.dayOfYear, publishedAt: d.publishedAt,
                               timeZoneID: zone.identifier, notesText: text, now: t0, ownerPubkey: o ?? owner)
        if let base {
            row.remoteEventID = base.id
            row.remoteCreatedAt = base.createdAt
            row.syncStateRaw = SyncState.synced.rawValue
        }
        context.insert(row)
        try context.save()
        return row
    }

    private func row(_ date: String, owner o: String? = nil, in ctx: ModelContext? = nil) throws -> JournalEntry {
        let key: String? = JournalEntry.key(owner: o ?? owner, dateString: date)
        return try XCTUnwrap((ctx ?? context).fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.entryKey == key })).first)
    }

    private func edit(_ date: String, _ text: String, at: Date) throws {
        let r = try row(date)
        r.notesText = text
        r.deletedAt = nil
        r.updatedAt = at
        if r.syncState == .synced { r.syncStateRaw = SyncState.localOnly.rawValue }
        try context.save()
    }

    private func delete(_ date: String, at: Date) throws {
        let r = try row(date)
        r.notesText = ""
        r.deletedAt = at
        r.updatedAt = at
        if r.syncState == .synced { r.syncStateRaw = SyncState.localOnly.rawValue }
        try context.save()
    }

    /// `gate` holds matching frames (and keeps reads from timing out while
    /// they're held); `ctx` is another context on the same store, as after
    /// a relaunch.
    private func pass(_ relays: [FakeRelay], read: [FakeRelay] = [], write: [URL]?, key: Data? = nil,
                      at: Date? = nil, isCurrent: @escaping @MainActor () -> Bool = { true },
                      gate: RelayGate? = nil, in ctx: ModelContext? = nil) -> PublishPass {
        let base = FakeTransport(relays: Dictionary(uniqueKeysWithValues: (relays + read).map { ($0.url, $0) }))
        let transport: RelayTransport = gate.map { GatedTransport(base: base, gate: $0) } ?? base
        var fetcher = RelayFetcher(transport: transport)
        fetcher.pageTimeout = gate == nil ? .milliseconds(300) : .seconds(20)
        var publisher = RelayPublisher(transport: transport); publisher.timeout = .milliseconds(300)
        let k = key ?? secret
        let now = at ?? t0
        return PublishPass(context: ctx ?? context, owner: KeyVault.pubkeyHex(for: k)!, secret: k,
                           set: RelaySet(read: (relays + read).map(\.url), write: write),
                           fetcher: fetcher, publisher: publisher, isCurrent: isCurrent, now: { now })
    }

    private func relays(_ names: String..., reply: FakeRelay.OkReply = .accept, events: [NostrEvent] = []) -> [FakeRelay] {
        names.map { let r = FakeRelay($0, events: events); r.okReply = reply; return r }
    }

    private func sent(_ relay: FakeRelay) -> [NostrEvent] {
        relay.publishedFrames.compactMap { frame in
            guard let a = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [Any], a.count == 2,
                  let data = try? JSONSerialization.data(withJSONObject: a[1]) else { return nil }
            return try? JSONDecoder().decode(NostrEvent.self, from: data)
        }
    }

    private func outbox(_ key: Data? = nil, in ctx: ModelContext? = nil) -> Outbox {
        Outbox(context: ctx ?? context, owner: KeyVault.pubkeyHex(for: key ?? secret)!)
    }

    private func earlier(_ date: String, in ctx: ModelContext? = nil) throws -> [EarlierVersion] {
        try (ctx ?? context).fetch(FetchDescriptor<EarlierVersion>()).filter { $0.dateString == date }
    }

    // MARK: - Publishing and acknowledgements

    /// C1: OK true from 2 distinct write relays is synced; the entry is then
    /// based on the event it published.
    func testPublishesNewDayAndTwoAcksMarkItSynced() async throws {
        try entry("2026-11-20", "first light")
        let w = relays("a", "b", "c")
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.signed, 1)
        XCTAssertEqual(s?.synced, 1)
        let r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .synced)
        for relay in w {
            let events = sent(relay)
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.id, r.remoteEventID)
            XCTAssertEqual(try NIP44.decryptFromSelf(events[0].content, privateKey: secret), "first light")
        }
    }

    /// C2, C7: 1 ack of 3 is sent, not synced, and the day keeps its local
    /// label; the retry sends the stored event byte for byte.
    func testOneAckOfThreeStaysPendingAndRetrySendsSameBytes() async throws {
        try entry("2026-11-20", "one ack")
        let first = relays("a") + relays("b", "c", reply: .reject)
        _ = try await pass(first, write: first.map(\.url)).run()
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)
        XCTAssertEqual(try outbox().state(dateString: "2026-11-20", write: first.map(\.url)), .sent)

        let again = relays("a", "b", "c")
        again[0].events = first[0].events
        let s = try await pass(again, write: again.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(s?.signed, 0, "no re-sign for a delivery failure")
        XCTAssertEqual(again[1].publishedFrames, first[1].publishedFrames, "same id, created_at and sig")
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
    }

    /// The importer never marks a day synced because this device's own event
    /// was seen on a relay: only the outbox's acks do.
    func testOwnEventSeenOnOneRelayDoesNotMarkDaySynced() async throws {
        try entry("2026-11-20", "own")
        let w = relays("a") + relays("b", "c", reply: .reject)
        _ = try await pass(w, write: w.map(\.url)).run()
        let days = RemoteJournal.days(from: w[0].events, owner: owner, privateKey: secret)
        try RemoteImporter(context: context, owner: owner).apply(days, zone: zone)
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)
    }

    // MARK: - §0.1 lookup gate (P29: the .unresolved gate)

    /// B1: 2 empty answers of 3 publish; the silent relay is asked again later.
    func testTwoEmptyOfThreePublishAndSilentRelayIsRemembered() async throws {
        try entry("2026-11-20", "two answers")
        let w = relays("a", "b") + [FakeRelay("c", behavior: .silent)]
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.synced, 1)
        let r = try XCTUnwrap(outbox().liveRow(dateString: "2026-11-20"))
        XCTAssertEqual(r.recheckRelays, [w[2].url])
    }

    /// B2: 1 empty answer of 3 defers quietly; nothing is sent; text kept.
    func testOneEmptyOfThreeDefersAndSendsNothing() async throws {
        try entry("2026-11-20", "not yet")
        let w = relays("a") + [FakeRelay("b", behavior: .silent), FakeRelay("c", behavior: .closeWithAuth)]
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.deferred, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertEqual(try row("2026-11-20").notesText, "not yet")
        XCTAssertNotNil(try outbox().liveRow(dateString: "2026-11-20")?.nextAttemptAt, "retried with backoff")
    }

    /// L3 saturation: a write relay whose page was capped is `.unresolved`
    /// and never counts toward "no copy".
    func testSaturatedWriteRelayNeverPermitsPublish() async throws {
        try entry("2026-11-20", "capped")
        // Two versions in one second, a page size of 1: relay "b" is capped.
        let x = try remote("2026-11-20", "x", at: 500, key: otherSecret)
        let y = try remote("2026-11-20", "y", at: 500, key: otherSecret)
        let z = try remote("2026-11-20", "z", at: 400, key: otherSecret)
        let b = FakeRelay("b", events: [x, y, z], pageCap: 1)
        let w = relays("a") + [b]
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.deferred, 1, "other authors' events are ignored, but the capped relay still isn't an answer")
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// B5, B6: a single write relay's empty answer publishes; its timeout defers.
    func testSingleWriteRelayNeedsItsOwnAnswer() async throws {
        try entry("2026-11-20", "one relay")
        let silent = [FakeRelay("only", behavior: .silent)]
        let deferred = try await pass(silent, write: silent.map(\.url)).run()
        XCTAssertEqual(deferred?.deferred, 1)
        let only = relays("only")
        let s = try await pass(only, write: only.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(s?.synced, 1, "Option A: one write relay, one ack")
    }

    /// A2, A5: an unknown write set or an empty one publishes nothing.
    func testUnknownOrEmptyWriteSetPublishesNothing() async throws {
        try entry("2026-11-20", "nowhere")
        let w = relays("a", "b")
        let unknown = try await pass(w, write: nil).run()
        let empty = try await pass(w, write: []).run()
        XCTAssertNil(unknown)
        XCTAssertNil(empty)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty && $0.requests.isEmpty })
        XCTAssertTrue(try outbox().rows(dateString: "2026-11-20").isEmpty, "nothing is even signed")
    }

    // MARK: - Unbased versions (r2.1, D-rows)

    /// D2, first send: an *older* version this device never saw stops the
    /// send. The day is a conflict with both texts kept.
    func testUnseenOlderVersionStopsFirstSendAndKeepsBothTexts() async throws {
        try entry("2026-11-20", "from A")
        let fromB = try remote("2026-11-20", "from B", at: Int(t0.timeIntervalSince1970) - 300)
        let w = relays("a", events: [fromB]) + relays("b", "c")
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty }, "never sent")
        let r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.notesText, "from A", "local text kept")
        XCTAssertEqual(try earlier("2026-11-20").map(\.notesText), ["from B"], "remote text kept")
        XCTAssertTrue(try XCTUnwrap(outbox().rows(dateString: "2026-11-20").first).supersededByRemote)
    }

    /// D2 / D1, retry: A's queued edit failed; B's edit then reached relays.
    /// A's retry refetches, finds B's version and never sends.
    func testDelayedRetryDoesNotOverwriteEditFromB() async throws {
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "A offline", at: t0)
        let first = relays("a", "b", "c", reply: .reject, events: [base])
        _ = try await pass(first, write: first.map(\.url)).run()
        let fromB = try remote("2026-11-20", "B later", at: Int(t0.timeIntervalSince1970) + 60)
        for r in first { r.okReply = .accept; r.events.append(fromB) }
        let s = try await pass(first, write: first.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(first.allSatisfy { $0.publishedFrames.count == 1 }, "the retry never went out")
        XCTAssertEqual(try row("2026-11-20").notesText, "A offline")
        XCTAssertEqual(try earlier("2026-11-20").map(\.notesText), ["B later"])
    }

    /// B3: a version on a read-only relay also stops the send.
    func testVersionOnReadOnlyRelayStopsTheSend() async throws {
        try entry("2026-11-20", "mine")
        let readOnly = FakeRelay("readonly", events: [try remote("2026-11-20", "web", at: 50)])
        let w = relays("a", "b")
        let s = try await pass(w, read: [readOnly], write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// §0.1 item 3, D3: a write relay that didn't answer before the send is
    /// asked again; an unmerged version found there (even an older one) is
    /// a conflict, never ignored.
    func testSilentRelayRecheckedLaterAndUnmergedVersionBecomesConflict() async throws {
        try entry("2026-11-20", "A text")
        let w = relays("a", "b") + [FakeRelay("c", behavior: .silent)]
        _ = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        let olderFromB = try remote("2026-11-20", "B text", at: Int(t0.timeIntervalSince1970) - 600)
        let c = FakeRelay("c", events: [olderFromB])
        let later = relays("a", "b") + [c]
        let s = try await pass(later, write: later.map(\.url), at: t0.addingTimeInterval(60)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertEqual(try row("2026-11-20").syncState, .conflict)
        XCTAssertEqual(try earlier("2026-11-20").map(\.notesText), ["B text"])
        XCTAssertTrue(c.publishedFrames.isEmpty, "nothing republished over it")
    }

    /// Once the silent relay answers with nothing unbased, it's crossed off.
    func testRecheckClearsWhenRelayAnswersClean() async throws {
        try entry("2026-11-20", "A text")
        let w = relays("a", "b") + [FakeRelay("c", behavior: .silent)]
        _ = try await pass(w, write: w.map(\.url)).run()
        let later = relays("a", "b", "c")
        _ = try await pass(later, write: later.map(\.url), at: t0.addingTimeInterval(60)).run()
        XCTAssertEqual(try outbox().liveRow(dateString: "2026-11-20")?.recheckRelays, [])
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
    }

    /// D5: a newer local edit supersedes the queued one, which is never resent.
    func testNewerEditSupersedesQueuedEventInThePass() async throws {
        try entry("2026-11-20", "v1")
        let w = relays("a", "b", "c", reply: .reject)
        _ = try await pass(w, write: w.map(\.url)).run()
        let firstId = try XCTUnwrap(sent(w[0]).first?.id)
        try edit("2026-11-20", "v2", at: t0.addingTimeInterval(10))
        for r in w { r.okReply = .accept }
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        let ids = sent(w[0]).map(\.id)
        XCTAssertEqual(ids.filter { $0 == firstId }.count, 1, "v1 never resent")
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(try row("2026-11-20").remoteEventID, ids.last)
    }

    // MARK: - S13: a secret key in the text holds the day

    /// S13 criterion 4: a private day holding any valid nsec is kept here and
    /// never signed or sent; once the key is removed it syncs as usual. The
    /// log says the day was held, with nothing of the key.
    func testPrivateDayWithASecretKeyIsHeldUntilTheKeyIsRemoved() async throws {
        let throwaway = try NostrKeys.nsec(try NostrKeys.generatePrivateKey())
        try entry("2026-11-20", "morning walk \(throwaway)")
        await MainActor.run { SyncLog.clearRecent() }
        let w = relays("a", "b")
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.signed, 0)
        XCTAssertEqual(s?.heldForKey, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty }, "nothing signed or sent")
        XCTAssertNil(try outbox().liveRow(dateString: "2026-11-20"))
        XCTAssertTrue(try row("2026-11-20").notesText == "morning walk \(throwaway)", "kept on this iPhone")
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)
        await Task.yield()
        let lines = SyncLog.recent
        XCTAssertTrue(lines.contains("held: contains a key"))
        XCTAssertFalse(lines.contains { $0.contains(String(throwaway.dropFirst(5).prefix(8))) }, "no part of the key")

        try edit("2026-11-20", "morning walk ", at: t0.addingTimeInterval(60))
        let after = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(after?.signed, 1)
        XCTAssertEqual(after?.synced, 1)
        XCTAssertEqual(try NIP44.decryptFromSelf(try XCTUnwrap(sent(w[0]).first).content, privateKey: secret),
                       "morning walk")
    }

    /// S13 criterion 4, public day: this account's own key as hex is held
    /// too; another account's hex key isn't a key to this check.
    func testPublicDayWithTheJournalKeyAsHexIsHeld() async throws {
        let row = try entry("2026-11-20", "note to self \(NostrKeys.hex(secret).uppercased())")
        row.isPrivate = false
        try context.save()
        let w = relays("a", "b")
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.heldForKey, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })

        try edit("2026-11-20", "an id \(NostrKeys.hex(otherSecret))", at: t0.addingTimeInterval(60))
        let after = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(after?.heldForKey, 0)
        XCTAssertEqual(after?.synced, 1, "another 64-hex value doesn't hold the day")
        XCTAssertEqual(try XCTUnwrap(sent(w[0]).first).kind, DailyEntry.kind)
    }

    // MARK: - Private writing is never sent readable

    private func publicRemote(_ date: String, _ text: String, at: Int) throws -> NostrEvent {
        try DailyEntry.template(day: day(date), notes: [text]).signed(privateKey: secret, createdAt: at)
    }

    private func importDays(_ events: [NostrEvent]) throws {
        try RemoteImporter(context: context, owner: owner, now: { self.t0 })
            .apply(RemoteJournal.days(from: events, owner: owner, privateKey: secret), zone: zone)
    }

    /// Runs a pass against relays holding `held`, then checks the events
    /// themselves, not the row's flag: what was queued and what each relay
    /// received is encrypted, and opens to `text`.
    private func assertSentEncrypted(_ text: String, on date: String, held: [NostrEvent],
                                     file: StaticString = #filePath, line: UInt = #line) async throws {
        let w = relays("a", "b", events: held)
        let s = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(s?.synced, 1, file: file, line: line)
        let queued = try outbox().rows(dateString: date)
            .map { try JSONDecoder().decode(NostrEvent.self, from: Data($0.eventJSON.utf8)) }
        XCTAssertEqual(queued.count, 1, file: file, line: line)
        for events in [queued] + w.map(sent) {
            let event = try XCTUnwrap(events.first, file: file, line: line)
            XCTAssertEqual(events.count, 1, file: file, line: line)
            XCTAssertTrue(DailyEntry.isPrivate(event), "sent readable", file: file, line: line)
            XCTAssertNotEqual(event.content, text, "sent readable", file: file, line: line)
            XCTAssertEqual(try? NIP44.decryptFromSelf(event.content, privateKey: secret), text, file: file, line: line)
        }
    }

    /// G3: a public day, a character typed and undone here, the same text
    /// made private on the web, then one more edit here.
    func testDayMadePrivateElsewhereIsNeverSentReadableAfterTypeAndUndo() async throws {
        let date = "2026-11-20"
        let pub = try publicRemote(date, "A", at: 100)
        try importDays([pub])
        XCTAssertFalse(try row(date).isPrivate)
        try edit(date, "Ax", at: t0)
        try edit(date, "A", at: t0.addingTimeInterval(1))
        XCTAssertEqual(try row(date).syncState, .localOnly, "undoing doesn't clear the unsent state")

        let priv = try remote(date, "A", at: 200)
        try importDays([priv])
        XCTAssertEqual(try row(date).remoteEventID, priv.id)
        XCTAssertEqual(try row(date).syncState, .synced)

        try edit(date, "A\n\nSECRET", at: t0.addingTimeInterval(60))
        try await assertSentEncrypted("A\n\nSECRET", on: date, held: [priv])
    }

    /// An ordinary privacy change, with nothing unsent here, comes through
    /// and the next edit is encrypted.
    func testDayMadePrivateElsewhereWithNothingUnsentIsSentEncrypted() async throws {
        let date = "2026-11-20"
        try importDays([try publicRemote(date, "A", at: 100)])
        XCTAssertFalse(try row(date).isPrivate)
        let priv = try remote(date, "A", at: 200)
        try importDays([priv])
        XCTAssertTrue(try row(date).isPrivate)
        XCTAssertEqual(try row(date).syncState, .synced)

        try edit(date, "A\n\nB", at: t0.addingTimeInterval(60))
        try await assertSentEncrypted("A\n\nB", on: date, held: [priv])
    }

    /// Private writing from before connecting joins a public day whose newest
    /// version can't be read. `later` is what the account holds once it can
    /// be read; the choice is then made on the conflict screen.
    private func joinIntoBlockedPublicDay(_ date: String, later: NostrEvent, choice: ConflictReview.Choice) throws {
        try importDays([try publicRemote(date, "PUBLIC", at: 100)])
        try RemoteImporter(context: context, owner: owner, now: { self.t0 })
            .apply([date: .blocked(eventId: String(repeating: "a", count: 64), createdAt: 400)], zone: zone)
        XCTAssertFalse(try row(date).isPrivate, "public until the private text joins it")
        let d = day(date)
        context.insert(JournalEntry(dateString: d.dateString, dayOfYear: d.dayOfYear, publishedAt: d.publishedAt,
                                    timeZoneID: zone.identifier, notesText: "GUEST SECRET", now: t0, ownerPubkey: nil))
        try context.save()
        try FirstConnectSort(context: context, owner: owner, now: { self.t0 }).run()
        XCTAssertEqual(try row(date).notesText, "PUBLIC\n\nGUEST SECRET")

        try importDays([later])
        XCTAssertEqual(try row(date).syncState, .conflict)
        try ConflictReview(context: context, owner: owner, now: { self.t0 }).apply([date: choice])
        XCTAssertEqual(try row(date).syncState, .localOnly, "the choice was applied")
    }

    func testBlockedJoinThenNewerPublicVersionKeepBothIsSentEncrypted() async throws {
        let later = try publicRemote("2026-11-21", "NEWER", at: 500)
        try joinIntoBlockedPublicDay("2026-11-21", later: later, choice: .keepBoth)
        try await assertSentEncrypted("NEWER\n\nPUBLIC\n\nGUEST SECRET", on: "2026-11-21", held: [later])
    }

    func testBlockedJoinThenNewerPublicVersionKeepThisIPhoneIsSentEncrypted() async throws {
        let later = try publicRemote("2026-11-21", "NEWER", at: 500)
        try joinIntoBlockedPublicDay("2026-11-21", later: later, choice: .keepThisIPhone)
        try await assertSentEncrypted("PUBLIC\n\nGUEST SECRET", on: "2026-11-21", held: [later])
    }

    func testBlockedJoinThenNewerPrivateVersionKeepThisIPhoneIsSentEncrypted() async throws {
        let later = try remote("2026-11-21", "NEWER", at: 500)
        try joinIntoBlockedPublicDay("2026-11-21", later: later, choice: .keepThisIPhone)
        try await assertSentEncrypted("PUBLIC\n\nGUEST SECRET", on: "2026-11-21", held: [later])
    }

    func testBlockedJoinThenDeletedInAccountKeepThisIPhoneIsSentEncrypted() async throws {
        let later = try EntryDeletion.template(pubkey: owner, dateString: "2026-11-21", eventId: String(repeating: "a", count: 64))
            .signed(privateKey: secret, createdAt: 500)
        try joinIntoBlockedPublicDay("2026-11-21", later: later, choice: .keepThisIPhone)
        try await assertSentEncrypted("PUBLIC\n\nGUEST SECRET", on: "2026-11-21", held: [later])
    }

    // MARK: - A matching version retires what this iPhone had waiting (P452)

    private let stuckDay = "2026-11-20"
    private var t0s: Int { Int(t0.timeIntervalSince1970) }

    /// One sync: what `seen` (by default every relay) holds is imported, then
    /// the publish pass runs, as `SyncService` does.
    @discardableResult
    private func sync(_ w: [FakeRelay], seen: [FakeRelay]? = nil, after seconds: TimeInterval) async throws -> PublishPass.Summary? {
        try importDays((seen ?? w).flatMap(\.events))
        return try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(seconds)).run()
    }

    /// The day is in step with `version`, with nothing waiting to be sent.
    private func assertSettled(on version: NostrEvent, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try row(stuckDay).syncState, .synced, file: file, line: line)
        XCTAssertEqual(try row(stuckDay).remoteEventID, version.id, file: file, line: line)
        XCTAssertNil(try outbox().liveRow(dateString: stuckDay), "nothing left waiting", file: file, line: line)
    }

    /// Writes `text`, syncs, and checks that both relays received it.
    private func assertNextEditReachesBoth(_ w: [FakeRelay], _ text: String, after seconds: TimeInterval,
                                           file: StaticString = #filePath, line: UInt = #line) async throws {
        try edit(stuckDay, text, at: t0.addingTimeInterval(seconds))
        let s = try await sync(w, after: seconds + 60)
        XCTAssertEqual(s?.synced, 1, file: file, line: line)
        XCTAssertEqual(try row(stuckDay).syncState, .synced, file: file, line: line)
        for relay in w {
            let last = try XCTUnwrap(sent(relay).last, file: file, line: line)
            XCTAssertEqual(last.kind, DailyEntry.kind, file: file, line: line)
            XCTAssertEqual(try? NIP44.decryptFromSelf(last.content, privateKey: secret), text, file: file, line: line)
        }
        // What any other device now reads from the account.
        let days = RemoteJournal.days(from: w.flatMap(\.events), owner: owner, privateKey: secret)
        guard case .entry(let held, _, _, _, _)? = days[stuckDay] else {
            return XCTFail("the account doesn't hold the day: \(String(describing: days[stuckDay]))", file: file, line: line)
        }
        XCTAssertEqual(held, text, file: file, line: line)
    }

    /// Two relays holding `A`, and `A` synced here.
    private func syncedDay(reply: FakeRelay.OkReply = .reject) throws -> [FakeRelay] {
        let base = try remote(stuckDay, "A", at: 100)
        try entry(stuckDay, "A", base: base)
        return relays("a", "b", reply: reply, events: [base])
    }

    /// Audit 01b865be: an edit waits here, another device saves the same
    /// text, and the day used to be a conflict with nothing to choose, with
    /// no later edit ever sent.
    func testMatchingVersionRetiresTheWaitingEditAndTheNextEditIsSent() async throws {
        let w = try syncedDay()
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        XCTAssertNotNil(try outbox().liveRow(dateString: stuckDay), "waiting to be sent")

        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.okReply = .accept; r.events.append(other) }
        let attempts = w.map(\.publishedFrames.count)
        for pass in 1...3 {
            let s = try await sync(w, after: 3600 * Double(pass))
            XCTAssertEqual(s?.conflicts, 0)
            try assertSettled(on: other)
        }
        XCTAssertEqual(w.map(\.publishedFrames.count), attempts, "the old copy is never sent again")
        XCTAssertTrue(try earlier(stuckDay).isEmpty)
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// An edit made after the match is never retired by meeting the same
    /// version again.
    func testEditAfterTheMatchStaysQueuedUntilItIsSent() async throws {
        let w = try syncedDay()
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.events.append(other) }
        try await sync(w, after: 3600)
        try assertSettled(on: other)

        try edit(stuckDay, "C", at: t0.addingTimeInterval(4000))
        try await sync(w, after: 4001)
        let waiting = try XCTUnwrap(outbox().liveRow(dateString: stuckDay)?.eventId)
        for r in w { r.okReply = .accept }
        try await sync(w, after: 8000)
        XCTAssertEqual(try row(stuckDay).remoteEventID, waiting, "the same queued event was delivered")
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        for r in w { XCTAssertEqual(sent(r).last?.id, waiting) }
    }

    /// The account's version matches an older edit, not the newer one still
    /// waiting: an ordinary conflict, and the newer edit stays queued.
    func testVersionMatchingOnlyAnOlderEditKeepsTheNewerOneWaiting() async throws {
        let w = try syncedDay()
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        try edit(stuckDay, "C", at: t0.addingTimeInterval(100))
        try await sync(w, after: 101)
        let waiting = try XCTUnwrap(outbox().liveRow(dateString: stuckDay)?.eventId)

        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.events.append(other) }
        try await sync(w, after: 3600)
        XCTAssertEqual(try row(stuckDay).syncState, .conflict)
        XCTAssertEqual(try row(stuckDay).notesText, "C")
        XCTAssertEqual(try outbox().liveRow(dateString: stuckDay)?.eventId, waiting)
        XCTAssertTrue(try ConflictReview(context: context, owner: owner).listsDay(stuckDay), "there is a choice to make")
    }

    /// Still deleted here: the waiting deletion is what the person wants, and
    /// no account version retires it, not even one with no text.
    func testWaitingDeletionOfADayStillDeletedIsNeverRetired() async throws {
        for text in ["B", ""] {
            let w = try syncedDay()
            try delete(stuckDay, at: t0)
            try await sync(w, after: 1)
            let waiting = try XCTUnwrap(outbox().liveRow(dateString: stuckDay))
            XCTAssertEqual(waiting.kind, 5)
            try RemoteImporter(context: context, owner: owner, now: { self.t0 }).apply(
                [stuckDay: .entry(text: text, isPrivate: true, eventId: "other", createdAt: t0s + 600,
                                  event: try remote(stuckDay, "B", at: t0s + 600))], zone: zone)
            XCTAssertTrue(waiting.isLive, "account text: '\(text)'")
            XCTAssertNotNil(try row(stuckDay).deletedAt)
            XCTAssertEqual(try row(stuckDay).syncState, .conflict)
            XCTAssertTrue(try ConflictReview(context: context, owner: owner).listsDay(stuckDay), "there is a choice to make")
            try context.delete(model: JournalEntry.self)
            try context.delete(model: OutboxEvent.self)
            try context.delete(model: EarlierVersion.self)
            try context.save()
        }
    }

    /// Deleted, then written again as what the account already says: the old
    /// deletion and the rewrite are both out of date.
    func testRewrittenDayThatMatchesRetiresItsOldDeletionToo() async throws {
        let w = try syncedDay()
        try delete(stuckDay, at: t0)
        try await sync(w, after: 1)
        try edit(stuckDay, "B", at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)
        XCTAssertEqual(Set(try outbox().rows(dateString: stuckDay).filter(\.isLive).map(\.kind)), [5, DailyEntry.kind])

        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.okReply = .accept; r.events.append(other) }
        let attempts = w.map(\.publishedFrames.count)
        for pass in 1...2 {
            try await sync(w, after: 3600 * Double(pass))
            try assertSettled(on: other)
        }
        XCTAssertEqual(w.map(\.publishedFrames.count), attempts, "neither is sent")
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// One relay accepted the edit before the other device's version came.
    func testPartlySentEditIsRetiredByAMatchingVersion() async throws {
        let w = try syncedDay()
        w[0].okReply = .accept
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        XCTAssertEqual(try outbox().state(dateString: stuckDay, write: w.map(\.url)), .sent)

        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.okReply = .accept; r.events.append(other) }
        for pass in 1...2 {
            try await sync(w, after: 3600 * Double(pass))
            try assertSettled(on: other)
        }
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// One relay accepted the deletion before the day was written again. The
    /// matching version came after it, so the day stays on both sides.
    func testPartlySentDeletionDoesNotRemoveTheMatchedDay() async throws {
        let w = try syncedDay()
        w[0].okReply = .accept
        try delete(stuckDay, at: t0)
        try await sync(w, after: 1)
        w[0].okReply = .reject
        try edit(stuckDay, "B", at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)

        let other = try remote(stuckDay, "B", at: t0s + 600)
        for r in w { r.okReply = .accept; r.events.append(other) }
        for pass in 1...2 {
            try await sync(w, after: 3600 * Double(pass))
            try assertSettled(on: other)
            XCTAssertEqual(try row(stuckDay).notesText, "B")
            XCTAssertNil(try row(stuckDay).deletedAt)
        }
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// The same, but the matching version is older than the deletion, and the
    /// relay holding the deletion was silent when it was met. That deletion
    /// covers the matching version, so for other devices the day would be
    /// gone: it has to be saved again, after the deletion.
    func testDayMatchingAVersionItsOwnDeletionCoversIsSavedAgain() async throws {
        let w = try syncedDay()
        w[0].okReply = .accept
        try delete(stuckDay, at: t0)
        try await sync(w, after: 1)
        w[0].okReply = .reject
        try edit(stuckDay, "B", at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)

        let other = try remote(stuckDay, "B", at: t0s - 600)
        w[1].events.append(other)
        for r in w { r.okReply = .accept }
        let s = try await sync(w, seen: [w[1]], after: 3600)
        XCTAssertEqual(s?.conflicts, 0)
        XCTAssertEqual(try row(stuckDay).notesText, "B")
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        let held = RemoteJournal.days(from: w.flatMap(\.events), owner: owner, privateKey: secret)
        guard case .entry("B", true, _, _, _)? = held[stuckDay] else {
            return XCTFail("gone for other devices: \(String(describing: held[stuckDay]))")
        }
        try await sync(w, after: 7200)
        XCTAssertNil(try row(stuckDay).deletedAt)
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// A readable copy of the day is on one relay, newer than the private
    /// version with the same text: the day is saved again, encrypted, so the
    /// readable copy isn't the one the account keeps.
    func testPartlySentReadableEditNewerThanAPrivateMatchIsReplacedEncrypted() async throws {
        let base = try publicRemote(stuckDay, "A", at: 100)
        try importDays([base])
        let w = relays("a", "b", reply: .reject, events: [base])
        w[0].okReply = .accept
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        XCTAssertFalse(DailyEntry.isPrivate(try XCTUnwrap(sent(w[0]).last)))

        let priv = try remote(stuckDay, "B", at: t0s - 600)
        w[1].events.append(priv)
        for r in w { r.okReply = .accept }
        try await sync(w, seen: [w[1]], after: 3600)
        XCTAssertTrue(try row(stuckDay).isPrivate)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        for r in w {
            let last = try XCTUnwrap(sent(r).last)
            XCTAssertTrue(DailyEntry.isPrivate(last), "sent readable")
            XCTAssertNotEqual(last.content, "B")
        }
    }

    /// The same readable copy, but its event was stopped by the check after
    /// sending. It still counts as possibly on a relay, and doesn't keep the
    /// day from being signed again.
    func testStoppedReadableEditNewerThanAPrivateMatchIsReplacedEncrypted() async throws {
        try importDays([try publicRemote(stuckDay, "A", at: 100)])
        let w = relays("a", "b", reply: .reject)
        w[0].okReply = .accept
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        // What the check after sending does when it meets the other version.
        let priv = try remote(stuckDay, "B", at: t0s - 600)
        let stopped = try XCTUnwrap(outbox().liveRow(dateString: stuckDay))
        try outbox().stopForRemote(stopped)
        try RemoteImporter(context: context, owner: owner, now: { self.t0 })
            .conflict(dateString: stuckDay, remote: RemoteJournal.days(from: [priv], owner: owner, privateKey: secret)[stuckDay])
        XCTAssertEqual(stopped.entryUpdatedAt, try row(stuckDay).updatedAt)

        w[1].events.append(priv)
        for r in w { r.okReply = .accept }
        try await sync(w, seen: [w[1]], after: 3600)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        for r in w {
            let last = try XCTUnwrap(sent(r).last)
            XCTAssertTrue(DailyEntry.isPrivate(last), "sent readable")
            XCTAssertEqual(try? NIP44.decryptFromSelf(last.content, privateKey: secret), "B")
        }
    }

    // MARK: Days an earlier build already left stuck

    /// The state the old code left: the matching version taken, the queued
    /// events kept, then stopped at their send.
    private func stuck(text: String = "B", matching other: NostrEvent, _ w: [FakeRelay]) async throws {
        for r in w { r.okReply = .accept; if !r.events.contains(other) { r.events.append(other) } }
        let r = try row(stuckDay)
        r.remoteEventID = other.id
        r.remoteCreatedAt = other.createdAt
        r.syncStateRaw = SyncState.synced.rawValue
        try context.save()
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(try row(stuckDay).syncState, .conflict)
        XCTAssertFalse(try ConflictReview(context: context, owner: owner).listsDay(stuckDay), "nothing to choose")
    }

    /// `B` waiting here, then stuck on the account's own `B`.
    private func stuckDayWithAWaitingEdit(isPrivate: Bool = true) async throws -> ([FakeRelay], NostrEvent) {
        let base = try isPrivate ? remote(stuckDay, "A", at: 100) : publicRemote(stuckDay, "A", at: 100)
        try importDays([base])
        let w = relays("a", "b", reply: .reject, events: [base])
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        let other = try remote(stuckDay, "B", at: t0s + 600)
        try await stuck(matching: other, w)
        return (w, other)
    }

    func testStuckDayNotEditedSinceIsSyncedWithoutASend() async throws {
        let (w, other) = try await stuckDayWithAWaitingEdit()
        let before = w.map(\.publishedFrames.count)
        for pass in 2...3 {
            try await sync(w, after: 3600 * Double(pass))
            try assertSettled(on: other)
        }
        XCTAssertEqual(w.map(\.publishedFrames.count), before, "nothing to send")
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// Its own edit may be on a relay and newer than the matching version, so
    /// it's sent once more, though its text hasn't changed since the stop.
    func testStuckDayNotEditedSinceIsSentWhenItsOldEventIsNewer() async throws {
        let w = try syncedDay()
        w[0].okReply = .accept
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        let other = try remote(stuckDay, "B", at: t0s - 600)
        try await stuck(matching: other, w)
        let s = try await sync(w, seen: [FakeRelay("b", events: [other])], after: 7200)
        XCTAssertEqual(s?.signed, 1)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        let again = try await sync(w, after: 10_800)
        XCTAssertEqual(again?.sent, 0, "only once")
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    func testStuckDayThatWasEditedIsSent() async throws {
        let (w, _) = try await stuckDayWithAWaitingEdit()
        try edit(stuckDay, "B\n\nwritten while stuck", at: t0.addingTimeInterval(4000))
        XCTAssertEqual(try row(stuckDay).syncState, .conflict, "an edit doesn't end a conflict")
        try await sync(w, after: 7200)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        for r in w {
            XCTAssertEqual(try? NIP44.decryptFromSelf(try XCTUnwrap(sent(r).last).content, privateKey: secret), "B\n\nwritten while stuck")
        }
        try await assertNextEditReachesBoth(w, "C", after: 20_000)
    }

    func testStuckDayThatWasDeletedIsDeletedInTheAccount() async throws {
        let (w, _) = try await stuckDayWithAWaitingEdit()
        try delete(stuckDay, at: t0.addingTimeInterval(4000))
        for pass in 2...3 { try await sync(w, after: 3600 * Double(pass)) }
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        XCTAssertNotNil(try row(stuckDay).deletedAt)
        for r in w { XCTAssertEqual(sent(r).last?.kind, 5) }
        guard case .deleted? = RemoteJournal.days(from: w.flatMap(\.events), owner: owner, privateKey: secret)[stuckDay] else {
            return XCTFail("still in the account")
        }
    }

    /// Stuck by a build without #91: the account's version is private and the
    /// row here still says public.
    func testStuckPublicDayWhoseAccountVersionIsPrivateIsSentEncrypted() async throws {
        let (w, _) = try await stuckDayWithAWaitingEdit(isPrivate: false)
        XCTAssertFalse(try row(stuckDay).isPrivate)
        let before = w.map { sent($0).count }
        try edit(stuckDay, "B\n\nSECRET", at: t0.addingTimeInterval(4000))
        try await sync(w, after: 7200)
        XCTAssertTrue(try row(stuckDay).isPrivate)
        for (r, n) in zip(w, before) {
            let new = sent(r).dropFirst(n)
            XCTAssertEqual(new.count, 1)
            XCTAssertTrue(new.allSatisfy(DailyEntry.isPrivate), "sent readable")
            XCTAssertEqual(try? NIP44.decryptFromSelf(try XCTUnwrap(new.first).content, privateKey: secret), "B\n\nSECRET")
        }
    }

    /// A deletion was stopped and the rewrite after it is still queued: both
    /// are retired, or the rewrite would put the day straight back.
    func testStuckRewrittenDayRetiresWhatIsStillQueued() async throws {
        let w = try syncedDay()
        try delete(stuckDay, at: t0)
        try await sync(w, after: 1)
        try edit(stuckDay, "B", at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)
        let other = try remote(stuckDay, "B", at: t0s + 600)
        try await stuck(matching: other, w)
        XCTAssertNotNil(try outbox().liveRow(dateString: stuckDay), "the rewrite is still queued")
        for pass in 2...3 {
            try await sync(w, after: 3600 * Double(pass))
            try assertSettled(on: other)
        }
        try await assertNextEditReachesBoth(w, "B\n\nC", after: 20_000)
    }

    /// A real conflict is never repaired: a newer account version is open and
    /// only a lagging relay, holding the old one, answers.
    func testConflictWithANewerOpenCopyIsNotRepaired() async throws {
        let (w, other) = try await stuckDayWithAWaitingEdit()
        let newer = try remote(stuckDay, "newer on web", at: t0s + 5000)
        try importDays([other, newer])
        XCTAssertTrue(try ConflictReview(context: context, owner: owner).listsDay(stuckDay))
        try await sync(w, after: 7200)
        XCTAssertEqual(try row(stuckDay).syncState, .conflict)
        XCTAssertTrue(try ConflictReview(context: context, owner: owner).listsDay(stuckDay), "still asks")
    }

    /// Deleted here while the account's newest version can't be read: the
    /// screen offers nothing, but that marker is open, so nothing is sent.
    func testDeletedDayWithAnUnreadableVersionIsNotRepaired() async throws {
        let (w, _) = try await stuckDayWithAWaitingEdit()
        try delete(stuckDay, at: t0.addingTimeInterval(4000))
        try RemoteImporter(context: context, owner: owner, now: { self.t0 })
            .apply([stuckDay: .blocked(eventId: String(repeating: "c", count: 64), createdAt: t0s + 5000)], zone: zone)
        XCTAssertFalse(try ConflictReview(context: context, owner: owner).listsDay(stuckDay))
        let before = w.map(\.publishedFrames.count)
        try await sync(w, after: 7200)
        XCTAssertEqual(try row(stuckDay).syncState, .conflict)
        XCTAssertEqual(w.map(\.publishedFrames.count), before)
    }

    // MARK: After the account's write relays change

    /// `B` saved to the old write relays, and the new ones (not yet holding
    /// anything of this iPhone's later writing).
    private func savedThenNewRelays() async throws -> [FakeRelay] {
        let w = try syncedDay(reply: .accept)
        try edit(stuckDay, "B", at: t0)
        try await sync(w, after: 1)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        return relays("c", "d", events: w[0].events)
    }

    func testVersionTakenAfterAWriteRelayChangeStaysSynced() async throws {
        let n = try await savedThenNewRelays()
        let web = try remote(stuckDay, "web", at: t0s + 600)
        for r in n { r.events.append(web) }
        for pass in 1...2 {
            try await sync(n, after: 3600 * Double(pass))
            try assertSettled(on: web)
            XCTAssertEqual(try row(stuckDay).notesText, "web")
        }
        XCTAssertTrue(n.allSatisfy { $0.publishedFrames.isEmpty }, "the old edit isn't sent to the new relays")
        try await assertNextEditReachesBoth(n, "web\n\nC", after: 20_000)
    }

    func testDeletionTakenAfterAWriteRelayChangeStaysSynced() async throws {
        let n = try await savedThenNewRelays()
        let k5 = try EntryDeletion.template(pubkey: owner, dateString: stuckDay, eventId: try XCTUnwrap(row(stuckDay).remoteEventID))
            .signed(privateKey: secret, createdAt: t0s + 600)
        for r in n { r.events.append(k5) }
        for pass in 1...2 {
            try await sync(n, after: 3600 * Double(pass))
            try assertSettled(on: k5)
            XCTAssertNotNil(try row(stuckDay).deletedAt)
        }
        XCTAssertTrue(n.allSatisfy { $0.publishedFrames.isEmpty })
        try await assertNextEditReachesBoth(n, "written again", after: 20_000)
    }

    func testDayRewrittenElsewhereAfterADeletionHereStaysSynced() async throws {
        let w = try syncedDay(reply: .accept)
        try delete(stuckDay, at: t0)
        try await sync(w, after: 1)
        XCTAssertEqual(try row(stuckDay).syncState, .synced)
        let n = relays("c", "d", events: w[0].events)
        let web = try remote(stuckDay, "web", at: t0s + 600)
        for r in n { r.events.append(web) }
        for pass in 1...2 {
            try await sync(n, after: 3600 * Double(pass))
            try assertSettled(on: web)
            XCTAssertNil(try row(stuckDay).deletedAt)
            XCTAssertEqual(try row(stuckDay).notesText, "web")
        }
        XCTAssertTrue(n.allSatisfy { $0.publishedFrames.isEmpty }, "the old deletion isn't sent")
        try await assertNextEditReachesBoth(n, "web\n\nC", after: 20_000)
    }

    /// Partly sent, then deleted before any version settled: the deletion is
    /// still wanted, so another device's version asks instead of replacing it.
    func testWaitingDeletionOfANeverSettledDayIsNotReplaced() async throws {
        try entry(stuckDay, "A")
        let w = relays("a", "b", reply: .reject)
        w[0].okReply = .accept
        try await sync(w, after: 1)
        w[0].okReply = .reject
        try delete(stuckDay, at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)
        XCTAssertEqual(try outbox().liveRow(dateString: stuckDay)?.kind, 5)
        XCTAssertNil(try row(stuckDay).remoteEventID)

        let web = try remote(stuckDay, "web", at: t0s + 600)
        for r in w { r.events.append(web) }
        try await sync(w, after: 3600)
        XCTAssertNotNil(try row(stuckDay).deletedAt)
        XCTAssertEqual(try row(stuckDay).syncState, .conflict)
        XCTAssertEqual(try outbox().liveRow(dateString: stuckDay)?.kind, 5)
        XCTAssertEqual(try ConflictReview(context: context, owner: owner).load().items.map(\.kind), [.deletedHere])
    }

    /// The same deletion, but the other device's version can't be read: the
    /// deletion waits and nothing is sent. Once it can be read, the person is
    /// asked; the day never comes back by itself.
    func testWaitingDeletionOfANeverSettledDayOutlastsAnUnreadableVersion() async throws {
        try entry(stuckDay, "A")
        let w = relays("a", "b", reply: .reject)
        w[0].okReply = .accept
        try await sync(w, after: 1)
        w[0].okReply = .reject
        try delete(stuckDay, at: t0.addingTimeInterval(10))
        try await sync(w, after: 11)
        let waiting = try XCTUnwrap(outbox().liveRow(dateString: stuckDay))
        XCTAssertEqual(waiting.kind, 5)

        let web = try remote(stuckDay, "web", at: t0s + 600)
        for r in w { r.okReply = .accept; r.events.append(web) }
        try RemoteImporter(context: context, owner: owner, now: { self.t0 })
            .apply([stuckDay: .blocked(eventId: web.id, createdAt: web.createdAt)], zone: zone)
        let before = w.map(\.publishedFrames.count)
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(w.map(\.publishedFrames.count), before, "nothing is sent while it can't be read")
        XCTAssertTrue(waiting.isLive)
        XCTAssertNotNil(try row(stuckDay).deletedAt)

        try await sync(w, after: 7200)
        XCTAssertNotNil(try row(stuckDay).deletedAt, "the day came back by itself")
        XCTAssertTrue(waiting.isLive)
        XCTAssertEqual(try ConflictReview(context: context, owner: owner).load().items.map(\.kind), [.deletedHere])
    }

    /// Only this day, and only this account.
    func testMatchRetiresNothingOfAnotherDayOrAccount() async throws {
        let w = try syncedDay()
        try edit(stuckDay, "B", at: t0)
        try entry("2026-11-21", "another day")
        try await sync(w, after: 1)
        let theirs = try entry(stuckDay, "B", owner: KeyVault.pubkeyHex(for: otherSecret)!)
        _ = try await pass(w, write: w.map(\.url), key: otherSecret).run()

        try importDays([try remote(stuckDay, "B", at: t0s + 600)])
        XCTAssertNil(try outbox().liveRow(dateString: stuckDay))
        XCTAssertNotNil(try outbox().liveRow(dateString: "2026-11-21"))
        XCTAssertNotNil(try outbox(otherSecret).liveRow(dateString: stuckDay))
        XCTAssertEqual(theirs.syncState, .localOnly)
    }

    /// S13 (Audit S2): the hold covers day events only. Deleting a synced day
    /// whose last local text held a key still sends its kind 5.
    func testDeletingADayHeldForAKeyStillSendsItsDeletion() async throws {
        let base = try remote("2026-11-20", "fine", at: 100)
        try entry("2026-11-20", "fine", base: base)
        try edit("2026-11-20", "oops \(try NostrKeys.nsec(secret))", at: t0)
        let w = relays("a", "b", events: [base])
        let held = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(held?.heldForKey, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })

        try delete("2026-11-20", at: t0.addingTimeInterval(60))
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        let k5 = try XCTUnwrap(sent(w[0]).first)
        XCTAssertEqual(k5.kind, 5)
        XCTAssertTrue(k5.tags.contains(["e", base.id]))
    }

    // MARK: - Tombstones (I4, G15)

    /// A local delete of a synced day sends a kind 5 covering that version.
    func testDeleteSendsKind5CoveringTheSyncedVersion() async throws {
        let base = try remote("2026-11-20", "gone soon", at: 100)
        try entry("2026-11-20", "gone soon", base: base)
        try delete("2026-11-20", at: t0)
        let w = relays("a", "b", events: [base])
        _ = try await pass(w, write: w.map(\.url)).run()
        let k5 = try XCTUnwrap(sent(w[0]).first)
        XCTAssertEqual(k5.kind, 5)
        XCTAssertTrue(k5.tags.contains(["a", EntryDeletion.address(pubkey: owner, dateString: "2026-11-20")]))
        XCTAssertTrue(k5.tags.contains(["e", base.id]))
        XCTAssertGreaterThanOrEqual(k5.createdAt, base.createdAt)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
    }

    /// A delete of a day that never reached a relay sends nothing.
    func testDeleteOfNeverPublishedDaySendsNothing() async throws {
        try entry("2026-11-20", "local")
        try delete("2026-11-20", at: t0)
        let w = relays("a", "b")
        _ = try await pass(w, write: w.map(\.url)).run()
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// I4 / G15: writing on a deleted day waits until its kind 5 is
    /// delivered; the revived entry is signed strictly after the deletion.
    func testRevivedDaySendsDeletionFirst() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        try delete("2026-11-20", at: t0)
        let w = relays("a", "b", reply: .reject, events: [base])
        _ = try await pass(w, write: w.map(\.url)).run()
        try edit("2026-11-20", "new", at: t0.addingTimeInterval(5))
        // The kind 5 still isn't acknowledged: the 36669 waits.
        let waiting = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(waiting?.waitingOnDeletion, 1)
        XCTAssertTrue(sent(w[0]).allSatisfy { $0.kind == 5 })
        for r in w { r.okReply = .accept }
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(7200)).run()
        let kinds = sent(w[0]).map(\.kind)
        XCTAssertEqual(kinds.last, DailyEntry.kind)
        XCTAssertEqual(kinds.dropLast().allSatisfy { $0 == 5 }, true, "the deletion went out first")
        let k5 = try XCTUnwrap(sent(w[0]).first)
        let revived = try XCTUnwrap(sent(w[0]).last)
        XCTAssertGreaterThan(revived.createdAt, k5.createdAt)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        XCTAssertEqual(try row("2026-11-20").remoteEventID, revived.id)
    }

    // MARK: - Isolation and safety

    /// E5: A's queued rows never send after B connects.
    func testSignOutAThenConnectBPublishesNothingFromA() async throws {
        try entry("2026-11-20", "A only")
        let w = relays("a", "b", reply: .reject)
        _ = try await pass(w, write: w.map(\.url)).run()
        let aIds = Set(try outbox().rows(dateString: "2026-11-20").map(\.eventId))
        for r in w { r.okReply = .accept }
        _ = try await pass(w, write: w.map(\.url), key: otherSecret, at: t0.addingTimeInterval(3600)).run()
        let after = w.flatMap { sent($0) }.filter { aIds.contains($0.id) }
        XCTAssertEqual(after.count, w.count, "only A's first attempt, nothing under B")
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly, "A's row untouched")
    }

    /// Audit M3: if the account or store changes mid-pass, nothing is sent.
    func testPassStopsWhenAccountIsNoLongerCurrent() async throws {
        try entry("2026-11-20", "stale")
        let w = relays("a", "b")
        _ = try await pass(w, write: w.map(\.url), isCurrent: { false }).run()
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// Conflict and blocked days are never signed or sent; guest rows wait
    /// for the first-connect sort.
    func testConflictBlockedAndGuestDaysAreNeverPublished() async throws {
        try entry("2026-11-18", "conflict").syncStateRaw = SyncState.conflict.rawValue
        try entry("2026-11-19", "").syncStateRaw = SyncState.blocked.rawValue
        let d = day("2026-11-20")
        context.insert(JournalEntry(dateString: d.dateString, dayOfYear: d.dayOfYear, publishedAt: d.publishedAt,
                                    timeZoneID: zone.identifier, notesText: "guest", now: t0, ownerPubkey: nil))
        try context.save()
        let w = relays("a", "b")
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.signed, 0)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// A queued row whose day the read pass then found in conflict is never
    /// sent, even when no relay shows the other version right now.
    func testQueuedRowOfConflictDayIsNeverSent() async throws {
        try entry("2026-11-20", "queued")
        let w = relays("a", "b", reply: .reject)
        _ = try await pass(w, write: w.map(\.url)).run()
        try row("2026-11-20").syncStateRaw = SyncState.conflict.rawValue
        try context.save()
        for r in w { r.okReply = .accept }
        _ = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.count == 1 }, "only the first attempt")
    }

    /// Interop §1.8: the event's date tags are the row's stored identity,
    /// never recomputed from a time zone.
    func testEventTagsComeFromStoredDayIdentity() async throws {
        let row = JournalEntry(dateString: "2026-11-20", dayOfYear: 324, publishedAt: 1_795_590_000,
                               timeZoneID: "Pacific/Kiritimati", notesText: "far east", now: t0, ownerPubkey: owner)
        context.insert(row)
        try context.save()
        let w = relays("a", "b")
        _ = try await pass(w, write: w.map(\.url)).run()
        let e = try XCTUnwrap(sent(w[0]).first)
        XCTAssertEqual(e.tagValue("d"), "2026-11-20")
        XCTAssertEqual(e.tagValue("day"), "324")
        XCTAssertEqual(e.tagValue("published_at"), "1795590000")
    }

    // MARK: - SyncService gates

    private func service(_ relays: [FakeRelay]) -> SyncService {
        let transport = FakeTransport(relays: Dictionary(uniqueKeysWithValues: relays.map { ($0.url, $0) }))
        var fetcher = RelayFetcher(transport: transport); fetcher.pageTimeout = .milliseconds(300)
        var publisher = RelayPublisher(transport: transport); publisher.timeout = .milliseconds(300)
        return SyncService(fetcher: fetcher, publisher: publisher)
    }

    /// Spec A: nothing is published before the disclosure is accepted.
    func testNothingPublishedBeforeDisclosure() async throws {
        try entry("2026-11-20", "private until told")
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.publishDeferral, .notAllowedYet)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// First connect on a new key (no relay list anywhere) while one
    /// bootstrap relay never finishes connecting: the pass still ends, at the
    /// disclosure, with nothing sent.
    func testFirstConnectReachesTheDisclosureDespiteARelayThatNeverConnects() async throws {
        // Audit #20 L1: with the fix reverted this hangs; fail it instead
        // (the scheme turns test time limits on; XCTest rounds up to 1 min).
        executionTimeAllowance = 60
        try entry("2026-11-20", "private until told")
        let relays = RelaySet.defaultRead.enumerated().map { FakeRelay($1.host!, behavior: $0 == 1 ? .neverConnects : .normal) }
        let sync = service(relays)
        let started = Date()
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "three page timeouts, not three of URLSession's")
        XCTAssertEqual(sync.publishDeferral, .notAllowedYet, "the state that brings up the sheet")
        XCTAssertFalse(sync.couldNotReach)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty }, "nothing before the disclosure")
    }

    /// Stuck on "Saving to your account" (iPhone, 2026-11-22): with the
    /// disclosure accepted and relay.nostr.band never connecting, a pass
    /// waited out that relay in each of its five reads before the first
    /// send (40 s at the real timeout) and was cancelled when the iPhone
    /// locked. The relay is now dialed once in the pass, and the day is saved
    /// to the two write relays that answered and acknowledged.
    func testPublishesDespiteADefaultRelayThatNeverConnects() async throws {
        // Audit #20 L1: with the fix reverted this hangs; fail it instead
        // (the scheme turns test time limits on; XCTest rounds up to 1 min).
        executionTimeAllowance = 60
        try entry("2026-11-20", "saved in one pass")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        // The defaults as on the iPhone: nostr.band never connects, damus
        // refuses the connection (its 503).
        let relays = RelaySet.defaultRead.map { url -> FakeRelay in
            switch url.host! {
            case "relay.nostr.band": return FakeRelay(url.host!, behavior: .neverConnects)
            case "relay.damus.io": return FakeRelay(url.host!, behavior: .refuseConnect)
            default: return FakeRelay(url.host!)
            }
        }
        let byHost = Dictionary(uniqueKeysWithValues: relays.map { ($0.url.host!, $0) })
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        // Waited on once, not once for each of the pass's seven reads.
        // Counted, not timed: a wall-clock bound fails on a slow CI runner.
        XCTAssertEqual(byHost["relay.nostr.band"]!.connectCount, 1, "the relay that never connects is dialed once")
        XCTAssertEqual(sync.lastPublish?.sent, 1)
        XCTAssertEqual(sync.lastPublish?.synced, 1)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        XCTAssertEqual(byHost["nos.lol"]!.publishedFrames.count, 1)
        XCTAssertEqual(byHost["relay.primal.net"]!.publishedFrames.count, 1)
        // Only the approved write relays are ever sent to.
        XCTAssertTrue(byHost["nostr.wine"]!.publishedFrames.isEmpty, "a read relay")
        XCTAssertTrue(byHost["relay.nostr.band"]!.publishedFrames.isEmpty)
    }

    /// The skipped relay never counts as having answered: when it is one of
    /// only two write relays that can be reached, nothing is sent.
    func testRelayDialedOnceStillNeverCountsAsAnswered() async throws {
        // Audit #20 L1: with the fix reverted this hangs; fail it instead
        // (the scheme turns test time limits on; XCTest rounds up to 1 min).
        executionTimeAllowance = 60
        try entry("2026-11-20", "stays here")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let list = try UnsignedEvent(kind: 10002, tags: [["r", "wss://nos.lol"], ["r", "wss://relay.nostr.band"]], content: "")
            .signed(privateKey: secret, createdAt: 1)
        let relays = RelaySet.defaultRead.map {
            FakeRelay($0.host!, events: [list], behavior: $0.host == "relay.nostr.band" ? .neverConnects : .normal)
        }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.relays?.write?.count, 2)
        XCTAssertEqual(sync.lastPublish?.sent, 0)
        XCTAssertEqual(sync.lastPublish?.deferred, 1, "one of two write relays answered: unknown, so not sent")
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)
    }

    /// The same with too few answers to know whether the account has a relay
    /// list: the write set stays unknown (never the defaults), even with the
    /// disclosure accepted, and Account says it couldn't reach the journal.
    func testTooFewBootstrapAnswersNeverPublishToDefaults() async throws {
        // Audit #20 L1: with the fix reverted this hangs; fail it instead
        // (the scheme turns test time limits on; XCTest rounds up to 1 min).
        executionTimeAllowance = 60
        try entry("2026-11-20", "stays here")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let relays = RelaySet.defaultRead.enumerated().map { FakeRelay($1.host!, behavior: $0 == 0 ? .normal : .neverConnects) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.publishDeferral, .relayListUnknown)
        XCTAssertNil(sync.relays?.write, "unknown, not the defaults")
        XCTAssertTrue(sync.couldNotReach)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// The app resets the service when an account connects and starts a pass
    /// straight away. That start must not be swallowed by the pass it just
    /// cancelled: it runs once the old one has closed its sockets.
    func testStartRightAfterResetRunsANewPass() async throws {
        // Audit #20 L1: with the fix reverted this hangs; fail it instead
        // (the scheme turns test time limits on; XCTest rounds up to 1 min).
        executionTimeAllowance = 60
        try entry("2026-11-20", "private until told")
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!) }
        let sync = service(relays)
        sync.start(owner: owner, secret: secret, context: context) { true }
        sync.reset()
        sync.start(owner: owner, secret: secret, context: context) { true }
        let started = Date()
        while sync.publishDeferral == nil, Date().timeIntervalSince(started) < 5 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(sync.publishDeferral, .notAllowedYet)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// Spec A, once per account on this iPhone: another account's
    /// acceptance (or the old account-less flag) never allows publishing.
    func testDisclosureIsPerAccount() async throws {
        try entry("2026-11-20", "mine")
        let repo = JournalRepository(context: context, activeOwner: owner)
        try repo.setFlag(JournalFlag.publishDisclosureAccepted)
        try repo.setFlag(PublishDisclosure.flagName(owner: KeyVault.pubkeyHex(for: otherSecret)!))
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.publishDeferral, .notAllowedYet)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
        let disclosure = PublishDisclosure(context: context, owner: owner)
        XCTAssertFalse(try disclosure.isAccepted())
        try disclosure.accept()
        XCTAssertTrue(try disclosure.isAccepted())
    }

    /// Spec B: a day written before connecting is published after the
    /// disclosure, sorted first (it was never sent as a guest row).
    func testGuestDayIsPublishedAfterDisclosure() async throws {
        let d = day("2026-11-20")
        context.insert(JournalEntry(dateString: d.dateString, dayOfYear: d.dayOfYear, publishedAt: d.publishedAt,
                                    timeZoneID: zone.identifier, notesText: "before connecting", now: t0, ownerPubkey: nil))
        try context.save()
        XCTAssertEqual(try PublishDisclosure(context: context, owner: owner).pendingCount(), 1)
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty }, "nothing before the disclosure")
        try PublishDisclosure(context: context, owner: owner).accept()
        await sync.run(owner: owner, secret: secret, context: context)
        let sentDays = relays.flatMap(sent).filter { $0.kind == DailyEntry.kind }.compactMap { $0.tagValue("d") }
        XCTAssertTrue(sentDays.contains("2026-11-20"))
        XCTAssertEqual(try row("2026-11-20").ownerPubkey, owner)
    }

    /// The sheet's count line counts this account's unsaved reflections only.
    func testDisclosureCountsUnsavedReflectionsOfThisAccount() throws {
        try entry("2026-11-18", "one")
        try entry("2026-11-19", "two")
        try entry("2026-11-20", "saved", base: try remote("2026-11-20", "saved", at: 100))
        try entry("2026-11-21", "")
        try entry("2026-11-22", "other's", owner: KeyVault.pubkeyHex(for: otherSecret)!)
        XCTAssertEqual(try PublishDisclosure(context: context, owner: owner).pendingCount(), 2)
        XCTAssertEqual(DisclosureCopy.countLine(2), "2 reflections will be backed up to your account.")
        XCTAssertEqual(DisclosureCopy.countLine(1), "1 reflection will be backed up to your account.")
    }

    /// After the disclosure, a resolved "no list" publishes to the default
    /// write relays only, never to the read-only defaults.
    func testPublishesToDefaultWriteRelaysOnlyAfterDisclosure() async throws {
        try entry("2026-11-20", "told")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertNil(sync.publishDeferral)
        XCTAssertEqual(sync.lastPublish?.synced, 1)
        for r in relays {
            XCTAssertEqual(!r.publishedFrames.isEmpty, RelaySet.defaultWrite.contains(r.url), r.url.absoluteString)
        }
    }

    /// A2: the relay-list lookup didn't resolve: defer, never the defaults.
    func testUnresolvedRelayListDefersPublishing() async throws {
        try entry("2026-11-20", "unknown list")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let relays = RelaySet.defaultRead.enumerated().map { i, url in
            FakeRelay(url.host!, behavior: i == 0 ? .normal : .silent)
        }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.publishDeferral, .relayListUnknown)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
    }

    /// A5 / Seth 3f1c5fd4: a list with no write relay publishes nowhere and
    /// records why (Prep's copy explains it in slice 4).
    func testZeroWriteRelaysNeverPublishesAndExplains() async throws {
        try entry("2026-11-20", "read only list")
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let list = try UnsignedEvent(kind: 10002, tags: [["r", "wss://relay.damus.io", "read"]], content: "")
            .signed(privateKey: secret, createdAt: 1)
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!, events: [list]) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.publishDeferral, .noWriteRelays)
        XCTAssertTrue(relays.allSatisfy { $0.publishedFrames.isEmpty })
    }

    // MARK: - Audit FAIL at 4d58d90 (Chief P30)

    /// Real relays keep only the newest 36669 per address.
    private func keepNewest(_ r: FakeRelay) {
        let newest = Dictionary(grouping: r.events.filter { $0.kind == DailyEntry.kind }, by: { $0.tagValue("d") ?? "" })
            .mapValues { $0.max { $0.createdAt < $1.createdAt }!.id }
        r.events = r.events.filter { $0.kind != DailyEntry.kind || newest[$0.tagValue("d") ?? ""] == $0.id }
    }

    private func kind5(_ date: String, target: String, at: Int) throws -> NostrEvent {
        try EntryDeletion.template(pubkey: owner, dateString: date, eventId: target).signed(privateKey: secret, createdAt: at)
    }

    /// H1 (Audit probe): web wrote V0 to every default relay; iOS imported it
    /// and edits twice. V0, still on a read-only relay, is older than the
    /// base and is not a conflict.
    func testOlderAncestorOnReadOnlyRelayIsNotAConflict() async throws {
        let v0 = try remote("2026-11-20", "from web", at: 100)
        try entry("2026-11-20", "from web", base: v0)
        let w = relays("a", "b", events: [v0])
        let readOnly = FakeRelay("readonly", events: [v0])
        try edit("2026-11-20", "ios edit 1", at: t0)
        let s1 = try await pass(w, read: [readOnly], write: w.map(\.url)).run()
        w.forEach(keepNewest)
        XCTAssertEqual(s1?.synced, 1)
        try edit("2026-11-20", "ios edit 2", at: t0.addingTimeInterval(60))
        let s2 = try await pass(w, read: [readOnly], write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(s2?.conflicts, 0, "V0 is an ancestor of the base, not an unseen edit")
        XCTAssertEqual(s2?.synced, 1)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
    }

    /// H1: a 3rd write relay that rejected V1 still holds V0; the next edit
    /// isn't stopped by it.
    func testWriteRelayThatMissedV1DoesNotStopNextEdit() async throws {
        let v0 = try remote("2026-11-20", "from web", at: 100)
        try entry("2026-11-20", "from web", base: v0)
        let w = relays("a", "b", events: [v0]) + relays("c", reply: .reject, events: [v0])
        try edit("2026-11-20", "v1", at: t0)
        _ = try await pass(w, write: w.map(\.url)).run()
        w.forEach(keepNewest)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        XCTAssertTrue(w[2].events.contains { $0.id == v0.id }, "c still has V0")
        try edit("2026-11-20", "v2", at: t0.addingTimeInterval(60))
        let s = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(s?.conflicts, 0)
        XCTAssertEqual(s?.synced, 1)
    }

    /// H1 keeps r2.1: an unseen edit newer than the base, even if older than
    /// this row, still stops the send.
    func testUnseenEditNewerThanBaseStillConflicts() async throws {
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "A later", at: t0)
        let fromB = try remote("2026-11-20", "B in between", at: 200)
        let w = relays("a", "b", events: [base, fromB])
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertEqual(try earlier("2026-11-20").map(\.notesText), ["B in between"])
    }

    /// M1 (Audit probe): delete a synced day, the kind 5 is delivered, then
    /// revive it. The real order, import then publish, sends the revival.
    func testReviveAfterDeliveredDeletionThroughImporter() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        try delete("2026-11-20", at: t0)
        let w = relays("a", "b", events: [base])
        _ = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        try edit("2026-11-20", "new", at: t0.addingTimeInterval(5))
        let days = RemoteJournal.days(from: w[0].events, owner: owner, privateKey: secret)
        try RemoteImporter(context: context, owner: owner).apply(days, zone: zone)
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly, "own kind 5 isn't a remote delete")
        let s = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(3600)).run()
        XCTAssertEqual(s?.synced, 1)
        XCTAssertEqual(try row("2026-11-20").notesText, "new")
    }

    /// M1: a kind 5 from another device, signed with the same key, still
    /// applies, even when this device has its own kind 5 rows for the day.
    func testKind5FromAnotherDeviceWithSameKeyStillApplies() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        try delete("2026-11-20", at: t0)
        let w = relays("a", "b", reply: .reject, events: [base])
        _ = try await pass(w, write: w.map(\.url)).run()
        XCTAssertFalse(try outbox().rows(dateString: "2026-11-20").filter { $0.kind == 5 }.isEmpty)
        // Revived here; another device deleted later.
        try edit("2026-11-20", "revived here", at: t0.addingTimeInterval(5))
        let theirs = try kind5("2026-11-20", target: base.id, at: Int(t0.timeIntervalSince1970) + 600)
        let days = RemoteJournal.days(from: [base, theirs], owner: owner, privateKey: secret)
        try RemoteImporter(context: context, owner: owner).apply(days, zone: zone)
        XCTAssertEqual(try row("2026-11-20").syncState, .conflict, "their delete meets a pending edit")
        XCTAssertEqual(try row("2026-11-20").notesText, "revived here")

        // Without pending edits it tombstones the day.
        let other = try remote("2026-11-21", "kept", at: 100)
        try entry("2026-11-21", "kept", base: other)
        let theirs2 = try kind5("2026-11-21", target: other.id, at: 200)
        try RemoteImporter(context: context, owner: owner)
            .apply(RemoteJournal.days(from: [other, theirs2], owner: owner, privateKey: secret), zone: zone)
        XCTAssertNotNil(try row("2026-11-21").deletedAt)
    }

    /// L1: a kind 5 the read pass didn't see, newer than the base, found by
    /// the pre-send refetch: conflict, nothing sent.
    func testUnseenKind5InPreSendRefetchIsConflict() async throws {
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "pending", at: t0)
        let theirs = try kind5("2026-11-20", target: base.id, at: Int(t0.timeIntervalSince1970) + 600)
        let w = relays("a", "b", events: [base, theirs])
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertEqual(try row("2026-11-20").syncState, .conflict)
        XCTAssertEqual(try row("2026-11-20").notesText, "pending")
    }

    /// L1: a kind 5 that only covers the base or older isn't a conflict.
    func testOldKind5AtOrBeforeBaseDoesNotStopSend() async throws {
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "pending", at: t0)
        let old = try kind5("2026-11-20", target: "00", at: 50)
        let w = relays("a", "b", events: [base, old])
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.synced, 1)
    }

    /// L1: reviving a day another device deleted signs strictly after that
    /// deletion, even with a clock behind it, and isn't stopped by it.
    func testReviveOfRemotelyDeletedDaySignsAfterTheDeletion() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        let future = Int(t0.timeIntervalSince1970) + 86_400
        let theirs = try kind5("2026-11-20", target: base.id, at: future)
        let w = relays("a", "b", events: [base, theirs])
        try RemoteImporter(context: context, owner: owner)
            .apply(RemoteJournal.days(from: w[0].events, owner: owner, privateKey: secret), zone: zone)
        XCTAssertNotNil(try row("2026-11-20").deletedAt)
        try edit("2026-11-20", "back again", at: t0)
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 0)
        XCTAssertEqual(s?.synced, 1)
        let revived = try XCTUnwrap(sent(w[0]).last)
        XCTAssertGreaterThan(revived.createdAt, future, "not hidden by the deletion")
    }

    /// End to end through SyncService (read, import, publish): delete,
    /// sync, revive, sync. The revival reaches relays and stays synced.
    func testSyncServiceDeleteThenReviveEndToEnd() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!, events: [base]) }
        let sync = service(relays)
        try delete("2026-11-20", at: Date.now)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.lastPublish?.synced, 1)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        relays.forEach(keepNewest)
        try edit("2026-11-20", "new", at: Date.now.addingTimeInterval(1))
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.lastPublish?.conflicts, 0)
        XCTAssertEqual(sync.lastPublish?.synced, 1)
        let r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .synced)
        XCTAssertEqual(r.notesText, "new")
        relays.forEach(keepNewest)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(try row("2026-11-20").syncState, .synced, "a later read leaves it alone")
        XCTAssertEqual(try row("2026-11-20").notesText, "new")
    }

    /// D5 (Phase 1 simulator, B: web kind 5 c9e816d2, then a new iOS
    /// marker): another device deletes a synced day, this iPhone applies the
    /// deletion, and the person writes on that day again. Through
    /// SyncService (read, import, publish) the next pass must sign a new
    /// 36669 newer than the deletion, with no conflict, although the same
    /// deletion is read again first. At 10ae4d6 the re-read deletion made
    /// the day a conflict and nothing was signed. Then (Chief P124) a newer
    /// deletion from another device still applies: the day ends deleted.
    func testReviveAfterAppliedRemoteDeletionPublishesAndANewerDeletionStillApplies() async throws {
        let base = try remote("2026-11-20", "old", at: 100)
        try entry("2026-11-20", "old", base: base)
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        let deletedAt = Int(Date.now.timeIntervalSince1970) - 60
        let theirs = try kind5("2026-11-20", target: base.id, at: deletedAt)
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!, events: [base, theirs]) }
        let sync = service(relays)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertNotNil(try row("2026-11-20").deletedAt, "the other device's deletion applied")
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)

        try edit("2026-11-20", "written again", at: Date.now)
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.lastPublish?.conflicts, 0)
        XCTAssertEqual(sync.lastPublish?.synced, 1, "the revive is published")
        var r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .synced, "not a conflict")
        XCTAssertEqual(r.notesText, "written again")
        let revived = try XCTUnwrap(sent(relays[0]).last { $0.kind == DailyEntry.kind })
        XCTAssertGreaterThan(revived.createdAt, deletedAt, "signed after the deletion")

        // A second pass after the revive (Audit P125): no conflict, and
        // nothing is sent again.
        relays.forEach(keepNewest)
        let framesBefore = relays.map { $0.publishedFrames.count }
        await sync.run(owner: owner, secret: secret, context: context)
        XCTAssertEqual(sync.lastPublish?.conflicts ?? 0, 0)
        XCTAssertEqual(relays.map { $0.publishedFrames.count }, framesBefore, "nothing sent twice")
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        XCTAssertEqual(try row("2026-11-20").notesText, "written again")

        // Another device deletes the day again, after the revive.
        let newer = try kind5("2026-11-20", target: revived.id, at: revived.createdAt + 60)
        relays.forEach { $0.events.append(newer) }
        await sync.run(owner: owner, secret: secret, context: context)
        r = try row("2026-11-20")
        XCTAssertNotNil(r.deletedAt, "the newer deletion applies")
        XCTAssertEqual(r.notesText, "")
        XCTAssertEqual(r.syncState, .synced)
    }

    // MARK: - Audit #16 L1

    /// L1: the pre-send refetch finds another device's kind 5 on its own
    /// (no 36669 beside it). The importer is told the account deleted the
    /// day, so an open copy of the account's earlier text is retired and
    /// never offered as "Your account" (Prep §10).
    func testPreSendLoneKind5IsADeletionNotNothing() async throws {
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "mine", at: t0)
        context.insert(EarlierVersion(ownerPubkey: owner, dateString: "2026-11-20", notesText: "account text",
                                      reason: .remoteInConflict, eventId: String(repeating: "e", count: 64),
                                      surfaced: true, eventCreatedAt: 300, now: t0))
        try context.save()
        let k5 = try kind5("2026-11-20", target: base.id, at: 900)
        let w = relays("a", "b", events: [k5])
        let s = try await pass(w, write: w.map(\.url)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertEqual(try row("2026-11-20").syncState, .conflict)
        XCTAssertEqual(try row("2026-11-20").notesText, "mine")
        let review = ConflictReview(context: context, owner: owner)
        XCTAssertEqual(try review.load().items.map(\.kind), [.deletedFromAccount], "§10: a §7 row")
        XCTAssertEqual(try review.load().items.map(\.accountText), [""], "the deleted account text is never offered")
        try review.apply(["2026-11-20": .keepAccount])
        XCTAssertEqual(try row("2026-11-20").syncState, .conflict, "never marked saved with deleted text")
    }

    // MARK: - D1/P102: a pass ended between record and markSynced

    /// Holds the re-check after a send: the first day refetch (36669, `#d`)
    /// once an EVENT frame has gone out. The pre-send refetch passes.
    private func postSendRecheckGate() -> RelayGate {
        final class Flag: @unchecked Sendable {
            private let lock = NSLock(); private var on = false
            func set() { lock.withLock { on = true } }
            var value: Bool { lock.withLock { on } }
        }
        let sentEvent = Flag()
        return RelayGate { array in
            if array.first as? String == "EVENT" { sentEvent.set(); return false }
            guard sentEvent.value, array.first as? String == "REQ", array.count >= 3,
                  let f = array[2] as? [String: Any] else { return false }
            return (f["kinds"] as? [Int]) == [DailyEntry.kind] && f["#d"] != nil
        }
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let started = Date()
        while !condition() {
            if Date().timeIntervalSince(started) > 10 { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func service(_ relays: [FakeRelay], gate: RelayGate?) -> SyncService {
        let base = FakeTransport(relays: Dictionary(uniqueKeysWithValues: relays.map { ($0.url, $0) }))
        let transport: RelayTransport = gate.map { GatedTransport(base: base, gate: $0) } ?? base
        var fetcher = RelayFetcher(transport: transport)
        fetcher.pageTimeout = gate == nil ? .milliseconds(300) : .seconds(20)
        var publisher = RelayPublisher(transport: transport); publisher.timeout = .milliseconds(300)
        return SyncService(fetcher: fetcher, publisher: publisher)
    }

    /// D1/P102: iOS sends an edit, two write relays acknowledge it, and the
    /// app is killed during the re-check after the send, before markSynced.
    /// On relaunch the next pass runs that re-check and marks the day
    /// synced; a web edit made after that recovery, based on iOS's event,
    /// then replaces it (archived first) as for any synced day, not as a
    /// conflict. (In the live repro, a4ecea5b then 08cfdfca, the web edit
    /// landed before the relaunch; that order is still a conflict by design,
    /// see `owedRecheck`.) At 10ae4d6 nothing ever marks it
    /// synced: the day keeps its old base and the web edit is a conflict.
    func testPassKilledBeforeMarkSyncedIsMarkedSyncedNextPassAndLaterRemoteEditImports() async throws {
        executionTimeAllowance = 60
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try JournalRepository(context: context, activeOwner: owner).setFlag(PublishDisclosure.flagName(owner: owner))
        try edit("2026-11-20", "from iPhone", at: .now)
        let relays = RelaySet.defaultRead.map { FakeRelay($0.host!, events: [base]) }
        let write = RelaySet.defaultWrite

        // The pass that's killed: held in its re-check after the send.
        let gate = postSendRecheckGate()
        let killed = service(relays, gate: gate)
        killed.start(owner: owner, secret: secret, context: context, isCurrent: { true })
        try await waitUntil("the re-check after the send") { gate.heldCount > 0 }
        let sentRow = try XCTUnwrap(outbox().liveRow(dateString: "2026-11-20"))
        XCTAssertEqual(DeliveryRules.state(acked: sentRow.ackedRelays, write: write), .synced, "acks recorded")
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly, "killed before markSynced")
        XCTAssertEqual(try row("2026-11-20").remoteEventID, base.id)
        let sentId = sentRow.eventId

        // Relaunch: a new context on the same store and a new service. The
        // read runs first, then the publish pass.
        let relaunched = ModelContext(container)
        relays.forEach(keepNewest)
        let sync = service(relays, gate: nil)
        await sync.run(owner: owner, secret: secret, context: relaunched)
        XCTAssertEqual(sync.lastPublish?.synced, 1, "the owed re-check ran, then markSynced")
        XCTAssertEqual(sync.lastPublish?.sent, 0, "not sent again")
        XCTAssertEqual(sync.lastPublish?.conflicts, 0)
        var r = try row("2026-11-20", in: relaunched)
        XCTAssertEqual(r.syncState, .synced)
        XCTAssertEqual(r.remoteEventID, sentId, "now based on the event it sent")
        XCTAssertEqual(r.notesText, "from iPhone")

        // The web then edits the day, based on iOS's event.
        let fromWeb = try remote("2026-11-20", "from web", at: sentRow.eventCreatedAt + 30)
        for relay in relays { relay.events.append(fromWeb); keepNewest(relay) }
        await sync.run(owner: owner, secret: secret, context: relaunched)
        guard case .done(let imported) = sync.status else { return XCTFail("the read didn't finish: \(sync.status)") }
        XCTAssertEqual(imported.replaced, 1)
        XCTAssertEqual(imported.conflicts, 0, "not a false conflict")
        XCTAssertEqual(sync.lastPublish?.conflicts, 0)
        r = try row("2026-11-20", in: relaunched)
        XCTAssertEqual(r.syncState, .synced)
        XCTAssertEqual(r.notesText, "from web")
        XCTAssertEqual(r.remoteEventID, fromWeb.id)
        let archived = try earlier("2026-11-20", in: relaunched)
        XCTAssertEqual(archived.map(\.notesText), ["from iPhone"], "archived before it was replaced")
        XCTAssertEqual(archived.map(\.reason), [.replacedByRemote])

        // The killed pass never resumes; let its task end.
        killed.stop()
        gate.open()
        try await waitUntil("the killed pass to end") { killed.status != .reading }
    }

    /// D1/P102 keeps the safeguard: the owed re-check is the full post-send
    /// one (read ∪ write, any timestamp). A version this row didn't base on,
    /// found then (here only on a read-only relay, so not on the row's
    /// re-check list), stops the row and makes the day a conflict with both
    /// texts kept; it's never marked synced. This is also the documented
    /// residual: a remote edit that lands before the recovery re-check is a
    /// conflict, even one based on this event.
    func testOwedRecheckThatFindsAnUnbasedVersionStillStopsTheRow() async throws {
        executionTimeAllowance = 60
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "from iPhone", at: t0)
        let w = relays("a", "b", events: [base])
        let readOnly = FakeRelay("readonly", events: [base])
        let gate = postSendRecheckGate()
        let killed = Task { try await pass(w, read: [readOnly], write: w.map(\.url), gate: gate).run() }
        try await waitUntil("the re-check after the send") { gate.heldCount > 0 }
        let sentRow = try XCTUnwrap(outbox().liveRow(dateString: "2026-11-20"))
        XCTAssertEqual(sentRow.recheckRelays, [], "both write relays answered before the send")
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)

        let fromWeb = try remote("2026-11-20", "from web", at: sentRow.eventCreatedAt + 30)
        readOnly.events.append(fromWeb)
        let relaunched = ModelContext(container)
        let s = try await pass(w, read: [readOnly], write: w.map(\.url), at: t0.addingTimeInterval(60),
                               in: relaunched).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertEqual(s?.synced, 0)
        let r = try row("2026-11-20", in: relaunched)
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.notesText, "from iPhone", "local text kept")
        XCTAssertEqual(r.remoteEventID, base.id, "never based on its own event")
        XCTAssertEqual(try earlier("2026-11-20", in: relaunched).map(\.notesText), ["from web"], "remote text kept")
        XCTAssertTrue(try XCTUnwrap(outbox(in: relaunched).rows(dateString: "2026-11-20").first).supersededByRemote)

        killed.cancel()
        gate.open()
        _ = try? await killed.value
    }

    /// D1/P102, backgrounded: a pass cancelled during the re-check after a
    /// send never marks the day synced on a re-check that didn't run. At
    /// 10ae4d6 it did, even with another version on the relays then; here
    /// the next pass runs the re-check, finds it and stops the row.
    func testCancelledDuringRecheckIsNotMarkedSyncedAndNextPassRunsTheRecheck() async throws {
        executionTimeAllowance = 60
        let base = try remote("2026-11-20", "start", at: 100)
        try entry("2026-11-20", "start", base: base)
        try edit("2026-11-20", "from iPhone", at: t0)
        let w = relays("a", "b", events: [base])
        let gate = postSendRecheckGate()
        let backgrounded = Task { try await pass(w, write: w.map(\.url), gate: gate).run() }
        try await waitUntil("the re-check after the send") { gate.heldCount > 0 }
        let sentRow = try XCTUnwrap(outbox().liveRow(dateString: "2026-11-20"))
        let fromWeb = try remote("2026-11-20", "from web", at: sentRow.eventCreatedAt + 30)
        for relay in w { relay.events.append(fromWeb) }
        backgrounded.cancel()
        gate.open()
        let stopped = try await backgrounded.value
        XCTAssertEqual(stopped?.synced, 0)
        var r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .localOnly, "the re-check didn't run, so nothing is marked")
        XCTAssertEqual(r.remoteEventID, base.id)

        let s = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(60)).run()
        XCTAssertEqual(s?.conflicts, 1)
        XCTAssertEqual(s?.synced, 0)
        r = try row("2026-11-20")
        XCTAssertEqual(r.syncState, .conflict)
        XCTAssertEqual(r.notesText, "from iPhone")
        XCTAssertEqual(try earlier("2026-11-20").map(\.notesText), ["from web"])
    }

    /// D1/P102, no remote change: the next pass after a cancelled re-check
    /// marks the day synced without sending again, and a pass after that
    /// owes nothing (no extra reads).
    func testOwedRecheckRunsOnceThenTheRowIsDone() async throws {
        executionTimeAllowance = 60
        try entry("2026-11-20", "first light")
        let w = relays("a", "b")
        let gate = postSendRecheckGate()
        let backgrounded = Task { try await pass(w, write: w.map(\.url), gate: gate).run() }
        try await waitUntil("the re-check after the send") { gate.heldCount > 0 }
        backgrounded.cancel()
        gate.open()
        _ = try await backgrounded.value
        XCTAssertEqual(try row("2026-11-20").syncState, .localOnly)

        let s = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(60)).run()
        XCTAssertEqual(s?.synced, 1)
        XCTAssertEqual(s?.sent, 0)
        XCTAssertTrue(w.allSatisfy { $0.publishedFrames.count == 1 }, "sent once, never again")
        XCTAssertEqual(try row("2026-11-20").syncState, .synced)
        XCTAssertEqual(try row("2026-11-20").remoteEventID, sent(w[0]).first?.id)

        let requests = w.map(\.requests.count)
        let after = try await pass(w, write: w.map(\.url), at: t0.addingTimeInterval(120)).run()
        XCTAssertEqual(after?.synced, 0)
        XCTAssertEqual(w.map(\.requests.count), requests, "nothing owed: no re-check")
    }
}
