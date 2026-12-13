import XCTest
import SwiftUI
import UIKit
import SwiftData
import NostrCore
import DailyContent
import GratefulDayCore
@testable import GratefulDay

/// Share publicly (spec r2, P300): the note, the records and the sending rules.
@MainActor
final class ShareNoteTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Chicago")!

    /// AC4 / D2a: the iOS note is web's, byte for byte, for real days (both
    /// attribution kinds in the data, both emoji with U+FE0F, CRLF, tabs,
    /// blank lines with spaces, quotes and backslashes in the notes).
    func testContentMatchesWebByteForByte() throws {
        XCTAssertEqual(WebShareFixture.rows.count, 4)
        for row in WebShareFixture.rows {
            let day = try XCTUnwrap(TodayEditorModel.parse(row.dateString, timeZone: zone))
            XCTAssertEqual(day.day.dayOfYear, row.dayOfYear, row.dateString)
            let wisdom = try XCTUnwrap(DailyWisdom.item(for: day))
            XCTAssertEqual(wisdom.id, row.id, row.dateString)
            let affirmation = try XCTUnwrap(DailyAffirmation.text(for: day))
            let content = try XCTUnwrap(ShareNote.content(dayOfYear: day.day.dayOfYear, wisdom: wisdom,
                                                          affirmation: affirmation, notesText: WebShareFixture.webNotes))
            XCTAssertEqual(Array(content.utf8), Array(row.content.utf8), row.dateString)
        }
    }

    /// Web's rule for an adapted quote: no quotation marks, "After <author>".
    /// (No adapted item is in the bundled data yet, so this one is made up.)
    func testAdaptationAttributionFollowsWeb() throws {
        let json = #"{"id":"x","text":"Be kind.","author":"Someone","provenance":{"wording":"adaptation","url":"https://example.org","location":"1"}}"#
        let item = try JSONDecoder().decode(WisdomItem.self, from: Data(json.utf8))
        let content = ShareNote.content(dayOfYear: 2, wisdom: item, affirmation: "I am here.", notesText: "One")
        XCTAssertEqual(content, "Day 2 \u{1F33F}\n\n\u{2728} Be kind.\n\u{2014} After Someone\n\n\u{1F4AB} \"I am here.\"\n\n\u{1F64F} One\n\nhttps://gratefulday.space")
    }

    func testNoNotesNoNote() throws {
        let json = #"{"id":"x","text":"t","author":"a"}"#
        let item = try JSONDecoder().decode(WisdomItem.self, from: Data(json.utf8))
        XCTAssertNil(ShareNote.content(dayOfYear: 3, wisdom: item, affirmation: "x", notesText: " \n\n\t "))
    }

    /// D2a, Audit F5: exactly these tags, no `d`, `client` or `p`.
    func testTagsAreExactly() {
        XCTAssertEqual(ShareNote.tags(dayOfYear: 339), [["t", "gratefulday"], ["t", "gratefuldayspace"], ["day", "339"]])
        XCTAssertEqual(ShareNote.template(dayOfYear: 339, content: "c").kind, 1)
    }

    /// The private day says "encrypted"; a day made public on the web never
    /// does, anywhere on the row or sheet (Seth's clarification, AC9, Audit C2).
    func testPublicDayCopyNeverSaysEncrypted() {
        let publicDayTexts = [ShareCopy.title, ShareCopy.body, ShareCopy.secondLinePublic, ShareCopy.postingAs,
                              ShareCopy.share, ShareCopy.cancel, ShareCopy.button, ShareCopy.buttonLabel, ShareCopy.buttonHint,
                              ShareCopy.alreadyShared("9:14 AM"), ShareCopy.alreadyTried("9:14 AM"),
                              ShareCopy.notPosted, ShareCopy.unconfirmed, PrivacyCopy.publicDayLabel]
        for text in publicDayTexts { XCTAssertFalse(text.lowercased().contains("encrypt"), text) }
        XCTAssertTrue(ShareCopy.secondLinePrivate.contains("encrypted"))
        XCTAssertTrue(ShareCopy.body.contains("keep it, even if you delete it later"))
    }

    func testRelayCountWording() {
        XCTAssertEqual(ShareCopy.acceptedBy(1), "Accepted by 1 relay.")
        XCTAssertEqual(ShareCopy.acceptedBy(3), "Accepted by 3 relays.")
    }

    func testClassification() {
        let a = URL(string: "wss://a")!, b = URL(string: "wss://b")!, c = URL(string: "wss://c")!
        XCTAssertEqual(ShareOutcome.classify([a: .accepted, b: .rejected, c: .noAnswer]), .shared(relayCount: 1))
        XCTAssertEqual(ShareOutcome.classify([a: .accepted, b: .accepted]), .shared(relayCount: 2))
        XCTAssertEqual(ShareOutcome.classify([a: .rejected, b: .rejected]), .notPosted)
        XCTAssertEqual(ShareOutcome.classify([a: .notSent, b: .notSent]), .notPosted)
        XCTAssertEqual(ShareOutcome.classify([:]), .notPosted)
        // "Nothing was posted" only when nothing can have been stored (Audit F1).
        XCTAssertEqual(ShareOutcome.classify([a: .rejected, b: .noAnswer]), .unconfirmed)
        XCTAssertEqual(ShareOutcome.classify([a: .noAnswer, b: .noAnswer]), .unconfirmed)
    }
}

@MainActor
final class ShareServiceTests: XCTestCase {
    private var root: URL!
    private var records: ShareRecordStore!
    private let secret = try! NostrKeys.generatePrivateKey()
    private var owner: String { KeyVault.pubkeyHex(for: secret)! }
    private let zone = TimeZone(identifier: "America/Chicago")!
    /// The account's own write relays, from its kind 10002 on the bootstrap relays.
    private var w1: FakeRelay!, w2: FakeRelay!, w3: FakeRelay!
    private var bootstrap: [FakeRelay] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        records = ShareRecordStore(directory: root.appendingPathComponent("Store", isDirectory: true))
        w1 = FakeRelay("w1.example"); w2 = FakeRelay("w2.example"); w3 = FakeRelay("w3.example")
        let list = try UnsignedEvent(kind: 10002, tags: [["r", "wss://w1.example", "write"], ["r", "wss://w2.example"],
                                                          ["r", "wss://w3.example", "write"], ["r", "wss://readonly.example", "read"]],
                                     content: "").signed(privateKey: secret, createdAt: 1_700_000_000)
        bootstrap = RelaySet.defaultRead.map { FakeRelay($0.host!, events: [list]) }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func service(bootstrap: [FakeRelay]? = nil, writes: [FakeRelay]? = nil) -> ShareService {
        let all = (bootstrap ?? self.bootstrap) + (writes ?? [w1!, w2!, w3!])
        let transport = FakeTransport(relays: Dictionary(all.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a }))
        var fetcher = RelayFetcher(transport: transport)
        fetcher.pageTimeout = .seconds(1)
        var sender = ShareSender(transport: transport)
        sender.timeout = .seconds(1)
        let s = ShareService(records: records, fetcher: fetcher, sender: sender)
        s.now = { Date(timeIntervalSince1970: 1_796_481_000) }
        return s
    }

    private func preview(isPublicDay: Bool = false) throws -> GratefulDay.SharePreview {
        let day = try XCTUnwrap(TodayEditorModel.parse("2026-12-05", timeZone: zone))
        return try XCTUnwrap(GratefulDay.SharePreview.make(owner: owner, day: day, notesText: "Coffee.\n\nA walk.", isPublicDay: isPublicDay))
    }

    private func sentEvents(_ relays: [FakeRelay]) -> [NostrEvent] {
        relays.flatMap { $0.publishedFrames }.compactMap { frame in
            guard let array = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [Any],
                  let obj = array.last as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
            return try? JSONDecoder().decode(NostrEvent.self, from: data)
        }
    }

    /// AC3/AC4, Audit C1: what's signed and sent is the preview, byte for
    /// byte; one kind 1 with exactly the approved tags, to the account's
    /// 10002 write relays only; no 36669 anywhere.
    func testSharedNoteIsThePreviewSentToTheAccountsWriteRelays() async throws {
        let p = try preview()
        let s = service()
        let outcome = await s.share(p, secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .shared(relayCount: 3))
        let sent = sentEvents([w1, w2, w3])
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(Set(sent.map(\.id)).count, 1)
        let event = try XCTUnwrap(sent.first)
        XCTAssertTrue(event.isValid)
        XCTAssertEqual(event.kind, 1)
        XCTAssertEqual(event.pubkey, owner)
        XCTAssertEqual(Array(event.content.utf8), Array(p.content.utf8))
        XCTAssertEqual(event.tags, [["t", "gratefulday"], ["t", "gratefuldayspace"], ["day", "339"]])
        // Nothing to bootstrap-only or read-only relays, and never a 36669.
        XCTAssertTrue(bootstrap.allSatisfy { $0.publishedFrames.isEmpty })
        XCTAssertFalse(sentEvents(bootstrap + [w1, w2, w3]).contains { $0.kind == DailyEntry.kind })
        // Confirmed: the pending record is gone; only the time and count stay.
        XCTAssertNil(s.pending(owner: owner, date: "2026-12-05"))
        XCTAssertEqual(s.shared(owner: owner, date: "2026-12-05"),
                       .init(at: Date(timeIntervalSince1970: TimeInterval(event.createdAt)), relayCount: 3))
    }

    func testOneAcceptIsShared() async throws {
        w1.okReply = .reject; w2.okReply = .silent; w3.okReply = .duplicate
        let outcome = await service().share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .shared(relayCount: 1))
    }

    func testEveryRelayRejectingIsNotPosted() async throws {
        for r in [w1!, w2!, w3!] { r.okReply = .reject }
        let s = service()
        let outcome = await s.share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .notPosted)
        let pending = try XCTUnwrap(s.pending(owner: owner, date: "2026-12-05"))
        XCTAssertFalse(pending.maybePosted)
        XCTAssertNil(s.shared(owner: owner, date: "2026-12-05"))
    }

    /// Offline: the relay list can't be read, so nothing is sent at all.
    func testUnknownWriteRelaysSendNothing() async throws {
        let silent = RelaySet.defaultRead.map { FakeRelay($0.host!, behavior: .refuseConnect) }
        let outcome = await service(bootstrap: silent).share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .notPosted)
        XCTAssertTrue(sentEvents(silent + [w1, w2, w3]).isEmpty)
    }

    /// Audit F3: a send still in progress at the timeout may have gone out,
    /// so it's never "Nothing was posted" (here: sockets that never open).
    func testSendStillInProgressAtTheTimeoutIsUnconfirmed() async throws {
        let dead = ["w1.example", "w2.example", "w3.example"].map { FakeRelay($0, behavior: .neverConnects) }
        let outcome = await service(writes: dead).share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .unconfirmed)
    }

    /// Only a refused connection is "not sent".
    func testRefusedWriteRelaysAreNotPosted() async throws {
        let refused = ["w1.example", "w2.example", "w3.example"].map { FakeRelay($0, behavior: .refuseConnect) }
        let outcome = await service(writes: refused).share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .notPosted)
    }

    /// Audit F2: sharing again after a "may have been posted" attempt keeps
    /// that state, even when the new attempt is refused everywhere.
    func testSharingAgainKeepsTheEarlierMaybePosted() async throws {
        for r in [w1!, w2!, w3!] { r.okReply = .silent }
        let s = service()
        let first = await s.share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(first, .unconfirmed)
        for r in [w1!, w2!, w3!] { r.okReply = .reject }
        s.now = { Date(timeIntervalSince1970: 1_796_490_000) }
        let second = await s.share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(second, .unconfirmed)
        XCTAssertTrue(try XCTUnwrap(s.pending(owner: owner, date: "2026-12-05")).maybePosted)
    }

    /// S2: the account is checked again right before sending.
    func testAccountChangeBeforeSendingSendsNothing() async throws {
        var checks = 0
        let outcome = await service().share(try preview(), secret: secret, isCurrent: { checks += 1; return checks < 2 })
        XCTAssertEqual(outcome, .notPosted)
        XCTAssertTrue(sentEvents(bootstrap + [w1, w2, w3]).isEmpty)
        XCTAssertGreaterThanOrEqual(checks, 2)
    }

    func testNotCurrentAtConfirmSignsNothing() async throws {
        let s = service()
        let outcome = await s.share(try preview(), secret: secret, isCurrent: { false })
        XCTAssertEqual(outcome, .notPosted)
        XCTAssertNil(s.pending(owner: owner, date: "2026-12-05"))
    }

    /// S13 criterion 5 (Audit S3): the sign in ShareService refuses a note
    /// whose content holds a secret key, any account's nsec or this
    /// account's own hex, even if the sheet were bypassed. Nothing is kept
    /// or sent. After Remove it, the same day shares, and the note holds no key.
    func testANoteHoldingASecretKeyIsNeverSigned() async throws {
        let day = try XCTUnwrap(TodayEditorModel.parse("2026-12-05", timeZone: zone))
        let foreign = try NostrKeys.nsec(try NostrKeys.generatePrivateKey())
        for notes in ["Coffee. \(foreign)", "Coffee.\n\n\(NostrKeys.hex(secret))", "nostr:\(try NostrKeys.nsec(secret))"] {
            let p = try XCTUnwrap(GratefulDay.SharePreview.make(owner: owner, day: day, notesText: notes, isPublicDay: false))
            XCTAssertNotNil(SecretKeyGuard.finding(in: p.content, ownerPubkey: owner), "the sheet shows the warning")
            let s = service()
            let outcome = await s.share(p, secret: secret, isCurrent: { true })
            XCTAssertEqual(outcome, .notPosted)
            XCTAssertTrue(sentEvents([w1, w2, w3]).isEmpty)
            XCTAssertNil(s.pending(owner: owner, date: "2026-12-05"), "nothing signed or kept")
        }
        let cleaned = SecretKeyGuard.removingKeys(from: "Coffee. \(foreign)", ownerPubkey: owner)
        let p = try XCTUnwrap(GratefulDay.SharePreview.make(owner: owner, day: day, notesText: cleaned, isPublicDay: false))
        XCTAssertNil(SecretKeyGuard.finding(in: p.content, ownerPubkey: owner))
        let outcome = await service().share(p, secret: secret, isCurrent: { true })
        XCTAssertEqual(outcome, .shared(relayCount: 3))
        let event = try XCTUnwrap(sentEvents([w1]).first)
        XCTAssertFalse(event.content.lowercased().contains("nsec1"))
        XCTAssertFalse(event.content.contains(String(foreign.dropFirst(5).prefix(12))))
    }

    /// The key that signs must be the account shown.
    func testAnotherAccountsKeyIsRefused() async throws {
        let s = service()
        let outcome = await s.share(try preview(), secret: try NostrKeys.generatePrivateKey(), isCurrent: { true })
        XCTAssertEqual(outcome, .notPosted)
        XCTAssertTrue(sentEvents([w1, w2, w3]).isEmpty)
        XCTAssertNil(s.current()?.pending.first)
    }

    /// S6/AC7: a timeout is "may have been posted"; Try again resends the same
    /// event id and confirms it; nothing is re-signed.
    func testTryAgainResendsTheSameEvent() async throws {
        w1.okReply = .silent; w2.okReply = .reject; w3.okReply = .silent
        let s = service()
        let first = await s.share(try preview(), secret: secret, isCurrent: { true })
        XCTAssertEqual(first, .unconfirmed)
        let pending = try XCTUnwrap(s.pending(owner: owner, date: "2026-12-05"))
        XCTAssertTrue(pending.maybePosted)
        w1.okReply = .duplicate
        s.now = { Date(timeIntervalSince1970: 1_796_490_000) }
        let second = await s.retry(owner: owner, date: "2026-12-05", isCurrent: { true })
        XCTAssertEqual(second, .shared(relayCount: 1))
        let ids = Set(sentEvents([w1, w2, w3]).map(\.id))
        XCTAssertEqual(ids, [pending.event.id])
        XCTAssertEqual(s.shared(owner: owner, date: "2026-12-05")?.at,
                       Date(timeIntervalSince1970: TimeInterval(pending.event.createdAt)))
    }

    /// Once it may have been posted, a retry that sends nothing never says
    /// "Nothing was posted".
    func testRetryThatSendsNothingStaysMaybePosted() async throws {
        w1.okReply = .silent; w2.okReply = .silent; w3.okReply = .silent
        let s = service()
        _ = await s.share(try preview(), secret: secret, isCurrent: { true })
        for r in [w1!, w2!, w3!] { r.okReply = .reject }
        let again = await s.retry(owner: owner, date: "2026-12-05", isCurrent: { true })
        XCTAssertEqual(again, .unconfirmed)
        XCTAssertTrue(try XCTUnwrap(s.pending(owner: owner, date: "2026-12-05")).maybePosted)
    }

    /// Killed mid-send: the record says "sending", which reads as "may have been posted".
    func testSendingRecordReadsAsMaybePosted() throws {
        let event = try ShareNote.template(dayOfYear: 339, content: "x").signed(privateKey: secret, createdAt: 1)
        try records.update { $0.setPending(.init(event: event, date: "2026-12-05", state: .sending, mayHaveBeenPosted: false)) }
        XCTAssertTrue(try XCTUnwrap(service().newestPending(owner: owner)).maybePosted)
    }

    /// P299: switching accounts keeps the record; only its own account can
    /// resend it or see it.
    func testRecordBelongsToItsAccount() async throws {
        for r in [w1!, w2!, w3!] { r.okReply = .reject }
        let s = service()
        _ = await s.share(try preview(), secret: secret, isCurrent: { true })
        let other = KeyVault.pubkeyHex(for: try NostrKeys.generatePrivateKey())!
        XCTAssertNil(s.newestPending(owner: other))
        let retried = await s.retry(owner: other, date: "2026-12-05", isCurrent: { true })
        XCTAssertNil(retried)
        XCTAssertNotNil(s.newestPending(owner: owner))
    }

    func testDontSendAndDeletedDaysRemoveTheRecord() async throws {
        for r in [w1!, w2!, w3!] { r.okReply = .reject }
        let s = service()
        _ = await s.share(try preview(), secret: secret, isCurrent: { true })
        s.dontSend(owner: owner, date: "2026-12-05")
        XCTAssertNil(s.newestPending(owner: owner))
        XCTAssertFalse(FileManager.default.fileExists(atPath: records.fileURL.path))

        _ = await s.share(try preview(), secret: secret, isCurrent: { true })
        s.dropPending(owner: owner) { _ in true }
        XCTAssertNotNil(s.newestPending(owner: owner))
        s.dropPending(owner: owner) { $0 != "2026-12-05" }
        XCTAssertNil(s.newestPending(owner: owner))

        _ = await s.share(try preview(), secret: secret, isCurrent: { true })
        s.reflectionDeleted(owner: owner, date: "2026-12-05")
        XCTAssertNil(s.newestPending(owner: owner))
    }

    /// A second attempt can't start while one is in flight.
    func testOneAttemptAtATime() async throws {
        w1.okReply = .silent; w2.okReply = .silent; w3.okReply = .silent
        let s = service()
        let p = try preview()
        let key = secret
        let first = Task { @MainActor in await s.share(p, secret: key, isCurrent: { true }) }
        while !s.isSending { await Task.yield() }
        let second = await s.share(p, secret: key, isCurrent: { true })
        _ = await first.value
        XCTAssertEqual(second, .notPosted)
        XCTAssertEqual(Set(sentEvents([w1, w2, w3]).map(\.id)).count, 1)
    }
}

/// N3 / AC11: where the pending record lives and when it goes.
@MainActor
final class ShareRecordStoreTests: XCTestCase {
    private var root: URL!
    private var location: StoreLocation!
    private var records: ShareRecordStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        location = StoreLocation(directory: root.appendingPathComponent("Store", isDirectory: true))
        records = ShareRecordStore(directory: location.directory)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func pending(_ secret: Data, date: String = "2026-12-05") throws -> ShareRecords.Pending {
        let event = try ShareNote.template(dayOfYear: 339, content: "private words").signed(privateKey: secret, createdAt: 1)
        return .init(event: event, date: date, state: .notPosted, mayHaveBeenPosted: false)
    }

    func testFileIsInTheStoreDirectoryExcludedFromBackup() throws {
        let p = try pending(try NostrKeys.generatePrivateKey())
        try records.update { $0.setPending(p) }
        XCTAssertEqual(records.fileURL.deletingLastPathComponent().standardizedFileURL, location.directory.standardizedFileURL)
        XCTAssertEqual(records.fileURL.lastPathComponent, "shares.json")
        XCTAssertNotEqual(records.fileURL, location.storeURL)
        let values = try records.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        XCTAssertEqual(try records.load().pending(owner: p.event.pubkey, date: "2026-12-05"), p)
    }

    func testFileHasCompleteProtection() throws {
        try records.update { $0.setPending(try! self.pending(try! NostrKeys.generatePrivateKey())) }
        let attributes = try FileManager.default.attributesOfItem(atPath: records.fileURL.path)
        guard let protection = attributes[.protectionKey] as? FileProtectionType else {
            throw XCTSkip("The simulator reports no protection class; checked on a device.")
        }
        XCTAssertEqual(protection, .complete)
    }

    /// Never in UserDefaults (P298).
    func testNothingGoesToUserDefaults() throws {
        let before = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        try records.update { $0.setPending(try! self.pending(try! NostrKeys.generatePrivateKey())) }
        let after = UserDefaults.standard.dictionaryRepresentation()
        XCTAssertEqual(Set(after.keys), before)
        XCTAssertFalse(after.values.contains { "\($0)".contains("private words") })
    }

    /// F4: an unreadable or corrupt file is deleted whole on sign-out.
    func testForgetDeletesACorruptFile() throws {
        try FileManager.default.createDirectory(at: location.directory, withIntermediateDirectories: true)
        try Data("{ not json, but private words".utf8).write(to: records.fileURL)
        XCTAssertTrue(records.forget(owner: String(repeating: "ab", count: 32)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: records.fileURL.path))
    }

    /// F4 through sign-out itself: a corrupt file is gone afterwards.
    func testSignOutDeletesACorruptFile() throws {
        let store = JournalStore(location: location)
        store.openIfPossible(protectedDataAvailable: true)
        let account = AccountModel(vault: KeyVault(keychain: FakeKeychain()), shareRecords: records)
        account.refresh(context: store.container!.mainContext)
        _ = try account.createKey(context: store.container!.mainContext)
        try Data("{ not json, but private words".utf8).write(to: records.fileURL)
        XCTAssertEqual(account.signOut(context: store.container!.mainContext), .signedOut)
        XCTAssertFalse(FileManager.default.fileExists(atPath: records.fileURL.path))
    }

    /// F4: a readable file keeps the other accounts' records (P299).
    func testForgetKeepsOtherAccountsRecords() throws {
        let mine = try NostrKeys.generatePrivateKey(), theirs = try NostrKeys.generatePrivateKey()
        try records.update { $0.setPending(try! self.pending(mine)); $0.setPending(try! self.pending(theirs)) }
        XCTAssertTrue(records.forget(owner: KeyVault.pubkeyHex(for: mine)!))
        let left = try records.load()
        XCTAssertNil(left.newestPending(owner: KeyVault.pubkeyHex(for: mine)!))
        XCTAssertNotNil(left.newestPending(owner: KeyVault.pubkeyHex(for: theirs)!))
    }

    /// F4: a delete that fails is reported, never silently kept.
    func testForgetReportsAFailedDelete() throws {
        let failing = ShareRecordStore(directory: location.directory) { _ in throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: location.directory, withIntermediateDirectories: true)
        try Data("corrupt".utf8).write(to: failing.fileURL)
        XCTAssertFalse(failing.forget(owner: String(repeating: "ab", count: 32)))
        // A readable file whose rewrite deletes it (nothing left) also reports.
        try FileManager.default.removeItem(at: failing.fileURL)
        let secret = try NostrKeys.generatePrivateKey()
        try records.update { $0.setPending(try! self.pending(secret)) }
        XCTAssertFalse(failing.forget(owner: KeyVault.pubkeyHex(for: secret)!))
    }

    /// Sign-out forgets that account only; removing the account and local
    /// data deletes the file with `Store/`.
    func testSignOutAndRemovalDeleteTheRecords() throws {
        let store = JournalStore(location: location)
        store.openIfPossible(protectedDataAvailable: true)
        let keychain = FakeKeychain()
        let account = AccountModel(vault: KeyVault(keychain: keychain), shareRecords: records)
        account.refresh(context: store.container!.mainContext)
        _ = try account.createKey(context: store.container!.mainContext)
        guard case .connected(let mine) = account.state, let key = account.connectedKey() else { return XCTFail("not connected") }
        let other = try NostrKeys.generatePrivateKey()
        try records.update {
            $0.setPending(try! self.pending(key.secret))
            $0.setPending(try! self.pending(other))
            $0.setShared(owner: mine, date: "2026-12-04", .init(at: .now, relayCount: 2))
        }
        XCTAssertEqual(account.signOut(context: store.container!.mainContext), .signedOut)
        let left = try records.load()
        XCTAssertNil(left.newestPending(owner: mine))
        XCTAssertNil(left.shared(owner: mine, date: "2026-12-04"))
        XCTAssertNotNil(left.newestPending(owner: KeyVault.pubkeyHex(for: other)!))

        XCTAssertEqual(account.removeAccountAndData(context: store.container!.mainContext, store: store), .removed(backupsDeleted: 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: records.fileURL.path))
    }
}

/// Audit F1, Chief option A: the bottom block (second line, account,
/// warnings, failure, buttons) is pinned only when it fits in half the
/// sheet; otherwise the sheet is one scroll with the buttons at the very
/// end, after every line. Mode is decided by measured fit.
@MainActor
final class ShareSheetLayoutTests: XCTestCase {
    final class Box: @unchecked Sendable {
        var frames: [ShareSheetLayoutPart: CGRect] = [:]
        var mode: ShareSheetLayoutPart?
    }

    private struct Laid {
        let box: Box
        let screen: CGRect
        func frame(_ part: ShareSheetLayoutPart, _ label: String) throws -> CGRect {
            try XCTUnwrap(box.frames[part], "\(part) not laid out: \(label)")
        }
        /// The bottom of the last line above the buttons.
        var lastLineMaxY: CGFloat {
            [.secondLine, .postingAs, .alreadyShared, .alreadyTried, .failure].compactMap { box.frames[$0]?.maxY }.max() ?? 0
        }
    }

    private func layOut(size: DynamicTypeSize, width: CGFloat, height: CGFloat, notes: String,
                        isPublicDay: Bool, warnings: Bool, failure: ShareOutcome?) throws -> Laid {
        let zone = TimeZone(identifier: "America/Chicago")!
        let day = try XCTUnwrap(TodayEditorModel.parse("2026-12-05", timeZone: zone))
        let owner = String(repeating: "ab", count: 32)
        let preview = try XCTUnwrap(GratefulDay.SharePreview.make(owner: owner, day: day, notesText: notes, isPublicDay: isPublicDay))
        let event = try ShareNote.template(dayOfYear: 339, content: "x").signed(privateKey: try NostrKeys.generatePrivateKey(), createdAt: 1)
        let box = Box()
        let sheet = ShareSheet(preview: preview, accountName: AccountView.shortNpub(owner),
                               shared: warnings ? .init(at: .now, relayCount: 2) : nil,
                               maybePosted: warnings ? .init(event: event, date: "2026-12-05", state: .unconfirmed, mayHaveBeenPosted: true) : nil,
                               isSending: false, failure: failure,
                               onShare: {}, onRetry: {}, onCancel: {})
            .dynamicTypeSize(size)
            .environment(\.shareSheetLayout) { part, frame in
                if part == .pinnedMode || part == .scrollMode { box.mode = part } else { box.frames[part] = frame }
            }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = UIHostingController(rootView: sheet)
        window.makeKeyAndVisible()
        // Measure, switch mode if it fits, lay out again.
        for _ in 0..<3 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        window.layoutIfNeeded()
        window.isHidden = true
        return Laid(box: box, screen: window.bounds)
    }

    private let longDay = Array(repeating: "A long note about the day that goes on and on, the way a full day of gratitude does.", count: 60)
        .joined(separator: "\n\n")

    /// Default size, a short day, no warnings: pinned, everything on screen
    /// at once, the second line under the preview and above the buttons.
    func testDefaultSizeMinimalDayIsPinned() throws {
        for isPublicDay in [false, true] {
            let label = "large minimal public=\(isPublicDay)"
            let l = try layOut(size: .large, width: 375, height: 657, notes: "Coffee.\n\nA walk.",
                               isPublicDay: isPublicDay, warnings: false, failure: nil)
            XCTAssertEqual(l.box.mode, .pinnedMode, label)
            let second = try l.frame(.secondLine, label), buttons = try l.frame(.buttons, label)
            XCTAssertTrue(l.screen.contains(second), label)
            XCTAssertTrue(l.screen.contains(buttons), label)
            // Pinned: the preview scrolls behind the block, which sits at the
            // bottom of the sheet, below the preview's start.
            XCTAssertGreaterThan(second.minY, try l.frame(.preview, label).minY, label)
            XCTAssertGreaterThan(buttons.maxY, l.screen.maxY - 60, "block pinned to the bottom: \(label)")
            XCTAssertLessThanOrEqual(l.lastLineMaxY, buttons.minY, label)
        }
    }

    /// A long day in pinned mode: the preview scrolls, the block stays put.
    func testDefaultSizeLongDayStaysPinned() throws {
        let label = "large long"
        let l = try layOut(size: .large, width: 375, height: 657, notes: longDay, isPublicDay: false, warnings: false, failure: nil)
        XCTAssertEqual(l.box.mode, .pinnedMode, label)
        XCTAssertTrue(l.screen.contains(try l.frame(.secondLine, label)), label)
        XCTAssertTrue(l.screen.contains(try l.frame(.buttons, label)), label)
    }

    /// AX5, a 60-note day, every warning and the failure: one scroll, in
    /// order, the buttons after the last line and not on the first screen.
    func testAX5LongDayWithEveryWarningFallsBackToOneScroll() throws {
        for (width, height) in [(375.0, 657.0), (402, 814)] as [(CGFloat, CGFloat)] {
            for isPublicDay in [false, true] {
                let label = "AX5 \(Int(width))x\(Int(height)) public=\(isPublicDay)"
                let l = try layOut(size: .accessibility5, width: width, height: height, notes: longDay,
                                   isPublicDay: isPublicDay, warnings: true, failure: .unconfirmed)
                XCTAssertEqual(l.box.mode, .scrollMode, label)
                let preview = try l.frame(.preview, label), second = try l.frame(.secondLine, label)
                let failure = try l.frame(.failure, label), buttons = try l.frame(.buttons, label)
                XCTAssertLessThanOrEqual(preview.maxY, second.minY, "second line under the preview: \(label)")
                XCTAssertLessThanOrEqual(try l.frame(.alreadyTried, label).maxY, buttons.minY, label)
                XCTAssertLessThanOrEqual(l.lastLineMaxY, buttons.minY, "buttons after every line: \(label)")
                XCTAssertLessThanOrEqual(failure.maxY, buttons.minY, "Try again after its explanation: \(label)")
                XCTAssertGreaterThan(buttons.minY, l.screen.maxY, "buttons need a scroll past the lines: \(label)")
            }
        }
    }

    /// AX5 with nothing extra still doesn't fit half the sheet: one scroll.
    func testAX5MinimalFallsBackToo() throws {
        let label = "AX5 minimal"
        let l = try layOut(size: .accessibility5, width: 375, height: 657, notes: "Coffee.", isPublicDay: true, warnings: false, failure: nil)
        XCTAssertEqual(l.box.mode, .scrollMode, label)
        XCTAssertLessThanOrEqual(l.lastLineMaxY, try l.frame(.buttons, label).minY, label)
    }

    /// The failure state when pinned: Try again comes after its explanation.
    func testFailureInPinnedModeComesBeforeTryAgain() throws {
        let label = "large failure"
        let l = try layOut(size: .large, width: 402, height: 814, notes: "Coffee.", isPublicDay: false, warnings: false, failure: .notPosted)
        XCTAssertEqual(l.box.mode, .pinnedMode, label)
        let failure = try l.frame(.failure, label), buttons = try l.frame(.buttons, label)
        XCTAssertTrue(l.screen.contains(failure), label)
        XCTAssertLessThanOrEqual(failure.maxY, buttons.minY, label)
    }

    func testPinsOnlyWhenTheBlockFitsHalfTheSheet() {
        XCTAssertTrue(ShareSheet.pins(block: 300, sheet: 600))
        XCTAssertFalse(ShareSheet.pins(block: 301, sheet: 600))
        XCTAssertFalse(ShareSheet.pins(block: 0, sheet: 600), "not measured yet: one scroll")
        XCTAssertFalse(ShareSheet.pins(block: 100, sheet: 0))
    }
}
