import XCTest
import SwiftData
import Security
import UIKit
import NostrCore
@testable import GratefulDay

/// An in-memory Keychain whose every result can be forced.
final class FakeKeychain: KeychainStoring {
    struct Item { var data: Data; var accessibility: CFString }
    var items: [String: Item] = [:]
    var forcedRead: KeychainRead?
    var deleteStatus: OSStatus?
    var addStatus: OSStatus?
    var corruptReadBack = false
    var accountsFail = false
    /// Per-item failures (P338): deletes of these accounts fail with this
    /// status, and reads of these accounts return this result.
    var failDelete: [String: OSStatus] = [:]
    var forcedReadFor: [String: KeychainRead] = [:]
    /// Every delete call, in order, as "service|account".
    var deleteLog: [String] = []

    private func k(_ s: String, _ a: String, _ sync: Bool) -> String { "\(s)|\(a)|\(sync)" }

    func read(service: String, account: String, synchronizable: Bool) -> KeychainRead {
        if let forcedRead { return forcedRead }
        if let forced = forcedReadFor[account] { return forced }
        guard let item = items[k(service, account, synchronizable)] else { return .notFound }
        if corruptReadBack { return .found(Data(repeating: 7, count: 32)) }
        return .found(item.data)
    }

    func add(_ data: Data, service: String, account: String, synchronizable: Bool, accessibility: CFString) -> OSStatus {
        if let addStatus { return addStatus }
        let key = k(service, account, synchronizable)
        guard items[key] == nil else { return errSecDuplicateItem }
        items[key] = Item(data: data, accessibility: accessibility)
        return errSecSuccess
    }

    func delete(service: String, account: String, synchronizable: Bool) -> OSStatus {
        deleteLog.append("\(service)|\(account)")
        if let deleteStatus { return deleteStatus }
        if let failed = failDelete[account] { return failed }
        return items.removeValue(forKey: k(service, account, synchronizable)) == nil ? errSecItemNotFound : errSecSuccess
    }

    func accounts(service: String, synchronizable: Bool) -> Result<[String], OSStatusError> {
        if accountsFail { return .failure(OSStatusError(status: errSecInteractionNotAllowed)) }
        let prefix = "\(service)|"
        return .success(items.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix("|\(synchronizable)") }
            .map { String($0.dropFirst(prefix.count).split(separator: "|").first!) })
    }

    func item(service: String, account: String, sync: Bool) -> Item? { items[k(service, account, sync)] }
}

@MainActor
final class AccountTests: XCTestCase {
    private var root: URL!
    private var store: JournalStore!
    private var keychain: FakeKeychain!
    private var account: AccountModel!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let zone = TimeZone(identifier: "America/Chicago")!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = JournalStore(location: StoreLocation(directory: root.appendingPathComponent("Store", isDirectory: true)))
        store.openIfPossible(protectedDataAvailable: true)
        keychain = FakeKeychain()
        suiteName = "AccountTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        account = AccountModel(vault: KeyVault(keychain: keychain), defaults: defaults)
        account.refresh(context: context)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// A new launch: a new model over the same Keychain and defaults.
    private func relaunch() {
        account = AccountModel(vault: KeyVault(keychain: keychain), defaults: defaults)
        account.refresh(context: context)
    }

    private var context: ModelContext { store.container!.mainContext }
    private func day(_ s: String) -> JournalDay { TodayEditorModel.parse(s, timeZone: zone)! }
    private var primary: FakeKeychain.Item? {
        keychain.item(service: KeyVault.primaryService, account: KeyVault.primaryAccount, sync: false)
    }
    private func newSecret() throws -> Data { try NostrKeys.generatePrivateKey() }
    private func pubkey(_ secret: Data) -> String { KeyVault.pubkeyHex(for: secret)! }

    private func insert(_ text: String, on date: String, owner: String?) throws {
        let d = day(date)
        context.insert(JournalEntry(dateString: d.day.dateString, dayOfYear: d.day.dayOfYear, publishedAt: d.day.publishedAt,
                                    timeZoneID: zone.identifier, notesText: text, now: .now, ownerPubkey: owner))
        try context.save()
    }

    // MARK: Storage (design §3)

    func testCreateKeyStoresDeviceOnlyAndConnects() throws {
        XCTAssertEqual(account.state, .guest)
        let pub = try account.createKey(context: context)
        XCTAssertEqual(account.state, .connected(pubkey: pub))
        let item = try XCTUnwrap(primary)
        XCTAssertEqual(item.accessibility as String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertNil(keychain.item(service: KeyVault.primaryService, account: KeyVault.primaryAccount, sync: true), "never synchronized")
        XCTAssertEqual(account.backups, .backups([]), "no backup without an affirmative choice")
    }

    func testBackupIsSyncedWhenUnlockedOnlyOnRequest() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey()
        guard case .backups(let list) = account.backups else { return XCTFail() }
        XCTAssertEqual(list.map(\.pubkey), [pub])
        let item = try XCTUnwrap(keychain.item(service: KeyVault.backupService, account: list[0].account, sync: true))
        XCTAssertEqual(item.accessibility as String, kSecAttrAccessibleWhenUnlocked as String)
        XCTAssertTrue(list[0].account.hasPrefix("bk_"), "opaque name, no npub")
        XCTAssertFalse(list[0].account.contains(pub))
    }

    // MARK: §7 states — a failed read is never "no key"

    func testMarkerUnreadableIsUnknown() {
        account.refresh(context: nil)
        XCTAssertEqual(account.state, .unknown)
        XCTAssertThrowsError(try account.createKey(context: context))
    }

    func testKeychainFailureIsKeyUnavailableNeverGuest() {
        keychain.forcedRead = .failed(errSecInternalError)
        account.refresh(context: context)
        XCTAssertEqual(account.state, .keyUnavailable(errSecInternalError))
        XCTAssertThrowsError(try account.createKey(context: context))
    }

    func testLockedIsLocked() {
        keychain.forcedRead = .locked
        account.refresh(context: context)
        XCTAssertEqual(account.state, .locked)
    }

    func testKeyMissingNeverCreatesAKey() throws {
        let pub = try account.createKey(context: context)
        keychain.items.removeAll()
        account.refresh(context: context)
        XCTAssertEqual(account.state, .keyMissing(pubkey: pub))
        XCTAssertThrowsError(try account.createKey(context: context))
        XCTAssertNil(primary)
    }

    func testMismatchWhenKeyAndMarkerDiffer() throws {
        let pub = try account.createKey(context: context)
        keychain.items.removeAll()
        let other = try newSecret()
        _ = keychain.add(other, service: KeyVault.primaryService, account: KeyVault.primaryAccount,
                         synchronizable: false, accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        account.refresh(context: context)
        XCTAssertEqual(account.state, .mismatch(keyPubkey: pubkey(other), markerPubkey: pub))
    }

    func testReinstallKeyWithoutMarkerConnects() throws {
        let secret = try newSecret()
        _ = keychain.add(secret, service: KeyVault.primaryService, account: KeyVault.primaryAccount,
                         synchronizable: false, accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        account.refresh(context: context)
        XCTAssertEqual(account.state, .connected(pubkey: pubkey(secret)))
    }

    // MARK: Import (design §6a)

    func testImportAcceptsNsecAndHex() throws {
        let secret = try newSecret()
        XCTAssertEqual(KeyInput.parse(try NostrKeys.nsec(secret)), secret)
        XCTAssertEqual(KeyInput.parse("  " + NostrKeys.hex(secret).uppercased() + "\n"), secret)
        let pub = try account.importKey(try NostrKeys.nsec(secret), context: context)
        XCTAssertEqual(pub, pubkey(secret))
    }

    func testImportRejectsBadChecksum() throws {
        var nsec = try NostrKeys.nsec(try newSecret())
        // Change the last character to a different one. (Comparing against
        // the new last character let the original one back in about 1 run in 32.)
        let removed = nsec.removeLast()
        nsec.append(removed == "q" ? "p" : "q")
        XCTAssertNil(KeyInput.parse(nsec))
        XCTAssertNil(KeyInput.parse("npub1notakey"))
        XCTAssertThrowsError(try account.importKey(nsec, context: context)) { XCTAssertEqual($0 as? AccountModel.ActionError, .invalidKey) }
        XCTAssertNil(primary, "nothing stored")
    }

    func testImportVerifiesKeychainWriteAndRollsBack() throws {
        keychain.corruptReadBack = true
        XCTAssertThrowsError(try account.importKey(try NostrKeys.nsec(try newSecret()), context: context))
        XCTAssertNil(primary, "what was written was removed")
        XCTAssertEqual(account.state, .guest)
    }

    func testImportRefusedWhileConnected() throws {
        _ = try account.createKey(context: context)
        XCTAssertThrowsError(try account.importKey(try NostrKeys.nsec(try newSecret()), context: context)) {
            XCTAssertEqual($0 as? AccountModel.ActionError, .notAllowedNow)
        }
    }

    func testPasteReadsOnceAndClearsPasteboard() {
        let board = UIPasteboard(name: UIPasteboard.Name("gd-test-\(UUID().uuidString)"), create: true)!
        board.string = "nsec1example"
        XCTAssertEqual(PasteboardReader.readOnceAndClear(board), "nsec1example")
        XCTAssertNil(board.string, "cleared after reading")
        UIPasteboard.remove(withName: board.name)
    }

    // MARK: Restore (F3)

    func testRestoreFromBackupOnANewPhone() throws {
        let secret = try newSecret()
        _ = try KeyVault(keychain: keychain).saveBackup(secret)
        guard case .backups(let list) = account.backups, let backup = list.first else { return XCTFail() }
        let pub = try account.restore(backup, context: context)
        XCTAssertEqual(pub, pubkey(secret))
        XCTAssertEqual(account.state, .connected(pubkey: pub))
    }

    func testUnreadableBackupListIsUnavailableNotNone() {
        keychain.accountsFail = true
        XCTAssertEqual(account.backups, .unavailable)
    }

    // MARK: Sign out (F7, P16)

    func testSignOutKeepsJournalAndOwners() throws {
        let pub = try account.createKey(context: context)
        try insert("A's day", on: "2026-11-20", owner: pub)
        try insert("guest day", on: "2026-11-19", owner: nil)
        XCTAssertEqual(account.signOut(context: context), .signedOut)
        XCTAssertNil(primary, "key removed from this iPhone")
        XCTAssertEqual(account.state, .signedOut(pubkey: pub))
        let rows = try context.fetch(FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.dateString)]))
        XCTAssertEqual(rows.map(\.ownerPubkey), [nil, pub], "journal kept, owners kept")
    }

    func testSignOutStaysSignedInWhenKeychainDeleteFails() throws {
        let pub = try account.createKey(context: context)
        keychain.deleteStatus = errSecInternalError
        XCTAssertEqual(account.signOut(context: context), .stayedSignedIn)
        XCTAssertEqual(account.state, .connected(pubkey: pub))
        XCTAssertNotNil(primary)
    }

    func testSignOutNeverTouchesTheBackup() throws {
        _ = try account.createKey(context: context)
        try account.backUpKey()
        XCTAssertEqual(account.signOut(context: context), .signedOut)
        guard case .backups(let list) = account.backups else { return XCTFail() }
        XCTAssertEqual(list.count, 1)
    }

    func testNoBackupIsDetectedForTheSignOutWarning() throws {
        let pub = try account.createKey(context: context)
        XCTAssertEqual(account.hasBackup(for: pub), false)
        try account.backUpKey()
        XCTAssertEqual(account.hasBackup(for: pub), true)
    }

    func testReconnectingAResumesItsEntries() throws {
        let secret = try newSecret()
        let pub = try account.importKey(try NostrKeys.nsec(secret), context: context)
        try insert("A's day", on: "2026-11-20", owner: pub)
        _ = account.signOut(context: context)
        XCTAssertEqual(try JournalRepository(context: context, activeOwner: account.activeOwner).text(for: day("2026-11-20")), "",
                       "signed out: A's row isn't the editor's")
        _ = try account.importKey(try NostrKeys.nsec(secret), context: context)
        XCTAssertEqual(try JournalRepository(context: context, activeOwner: account.activeOwner).text(for: day("2026-11-20")), "A's day")
    }

    // MARK: P17 owner rules

    func testSignedOutEditOfAOwnedDayCreatesAGuestRowAndLeavesAUntouched() throws {
        let pub = try account.createKey(context: context)
        try insert("A wrote this", on: "2026-11-21", owner: pub)
        _ = account.signOut(context: context)
        let repo = JournalRepository(context: context, activeOwner: account.activeOwner)
        XCTAssertNil(account.activeOwner)
        try repo.save(text: "guest today", for: day("2026-11-21"))
        let rows = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.dateString == "2026-11-21" }))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.ownerPubkey == pub }?.notesText, "A wrote this", "A's row untouched")
        XCTAssertEqual(rows.first { $0.ownerPubkey == nil }?.notesText, "guest today")
    }

    func testConnectedEditorWritesOwnersRowOtherwiseGuest() throws {
        let pub = try account.createKey(context: context)
        try insert("owned", on: "2026-11-20", owner: pub)
        let repo = JournalRepository(context: context, activeOwner: pub)
        try repo.save(text: "owned, edited", for: day("2026-11-20"))
        try repo.save(text: "new day", for: day("2026-11-21"))
        let byDate = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<JournalEntry>()).map { ($0.dateString, $0) })
        XCTAssertEqual(byDate["2026-11-20"]?.ownerPubkey, pub)
        XCTAssertEqual(byDate["2026-11-20"]?.notesText, "owned, edited")
        XCTAssertEqual(byDate["2026-11-21"]?.ownerPubkey, pub, "a new day is the connected account's at once (#27)")
    }

    func testSignedOutEditorWritesAGuestRow() throws {
        let repo = JournalRepository(context: context, activeOwner: nil)
        try repo.save(text: "no account yet", for: day("2026-11-21"))
        XCTAssertNil(try context.fetch(FetchDescriptor<JournalEntry>()).first?.ownerPubkey)
    }

    func testEditingAGuestDayWhileConnectedMakesItTheAccounts() throws {
        try insert("written before signing in", on: "2026-11-21", owner: nil)
        let pub = try account.createKey(context: context)
        let repo = JournalRepository(context: context, activeOwner: pub)
        // Reading it doesn't claim it.
        XCTAssertEqual(try repo.text(for: day("2026-11-21")), "written before signing in")
        try repo.save(text: "written before signing in", for: day("2026-11-21"))
        XCTAssertNil(try context.fetch(FetchDescriptor<JournalEntry>()).first?.ownerPubkey, "an unchanged save claims nothing")
        try repo.save(text: "written before signing in\n\nand after", for: day("2026-11-21"))
        let rows = try context.fetch(FetchDescriptor<JournalEntry>())
        XCTAssertEqual(rows.count, 1, "claimed in place")
        XCTAssertEqual(rows[0].ownerPubkey, pub)
        XCTAssertEqual(rows[0].entryKey, JournalEntry.key(owner: pub, dateString: "2026-11-21"))
        XCTAssertEqual(rows[0].syncState, .localOnly)
        XCTAssertNil(rows[0].remoteEventID)
    }

    func testCalendarShowsSignedOutAccountDaysReadOnly() throws {
        try insert("A's day", on: "2026-11-10", owner: "aa")
        try insert("mine", on: "2026-11-12", owner: nil)
        let repo = JournalRepository(context: context, activeOwner: nil)
        let model = CalendarModel(repository: repo, today: { self.day("2026-11-21") })
        let days = Dictionary(uniqueKeysWithValues: model.grid.compactMap { $0 }.map { ($0.dateString, $0) })
        XCTAssertEqual(days["2026-11-10"]?.otherAccountOnly, true)
        XCTAssertEqual(days["2026-11-10"]?.hasReflection, false)
        XCTAssertEqual(days["2026-11-12"]?.hasReflection, true)
        XCTAssertEqual(model.monthCount, 1, "another account's day never counts")
        XCTAssertEqual(model.otherAccountReflectionCount, 1)
        XCTAssertEqual(try repo.otherAccountText(for: "2026-11-10"), "A's day")
        XCTAssertEqual(try repo.text(for: day("2026-11-10")), "", "not the editor's row")
    }

    /// Prep 117e6792 / Chief P172: the other-account count is rows, not
    /// dates. Two other accounts on one date plus one on another date are 3
    /// reflections on the Calendar line and on Remove; marking stays by date.
    func testOtherAccountCountIsReflectionsNotDates() throws {
        try insert("A", on: "2026-11-10", owner: "aa")
        try insert("B", on: "2026-11-10", owner: "bb")
        try insert("A again", on: "2026-11-11", owner: "aa")
        try insert("mine", on: "2026-11-12", owner: "cc")
        let repo = JournalRepository(context: context, activeOwner: "cc")
        XCTAssertEqual(try repo.otherAccountReflectionCount(), 3, "rows, not the 2 dates")
        let model = CalendarModel(repository: repo, today: { self.day("2026-11-21") })
        XCTAssertEqual(model.otherAccountReflectionCount, 3)
        XCTAssertEqual(AccountCopy.otherAccountKept(model.otherAccountReflectionCount),
                       "3 earlier reflections from another account are kept on this iPhone.")
        // Remove: the other-account number never exceeds the total.
        XCTAssertEqual(try repo.allReflectionCount(), 4)
        XCTAssertLessThanOrEqual(try repo.otherAccountReflectionCount(), try repo.allReflectionCount())
        XCTAssertEqual(AccountCopy.removeIncludesOther(try repo.otherAccountReflectionCount()),
                       "This includes 3 reflections from another account.")
        // Calendar marking stays one per date.
        XCTAssertEqual(try repo.otherAccountDates(from: "2026-11-01", through: "2026-11-30"), ["2026-11-10", "2026-11-11"])
    }

    /// The P170 run's data, signed out: A on 11-25 and 11-27, B on 11-25 and
    /// 11-26. The Calendar line says 4 (it said 3 when it counted dates).
    func testSignedOutCountMatchesP170Rows() throws {
        for (date, owner) in [("2026-11-25", "aa"), ("2026-11-27", "aa"), ("2026-11-25", "bb"), ("2026-11-26", "bb")] {
            try insert("x", on: date, owner: owner)
        }
        let repo = JournalRepository(context: context, activeOwner: nil)
        let model = CalendarModel(repository: repo, today: { self.day("2026-11-27") })
        XCTAssertEqual(AccountCopy.otherAccountKept(model.otherAccountReflectionCount),
                       "4 earlier reflections from another account are kept on this iPhone.")
        XCTAssertLessThanOrEqual(try repo.otherAccountReflectionCount(), try repo.allReflectionCount())
    }

    /// Prep fa77766 (P161): the two encryption claims cover private
    /// reflections only, since public days are published as plaintext.
    func testEncryptionCopyCoversPrivateReflectionsOnly() {
        XCTAssertEqual(DisclosureCopy.encrypted, "Your private reflections are encrypted, so they can only be read with your key.")
        XCTAssertEqual(DisclosureCopy.learnMoreIntro,
                       "The words of your private reflections are encrypted. The dates and times you save or edit an entry can be seen by others.")
    }

    func testOtherAccountDaysNeverCountTowardMilestones() throws {
        for d in 1...6 { try insert("A", on: String(format: "2026-11-%02d", d), owner: "aa") }
        let repo = JournalRepository(context: context, activeOwner: nil)
        try repo.markPassedOnFirstUseOnce(today: "2026-11-21")
        try repo.save(text: "first of mine", for: day("2026-11-21"))
        XCTAssertEqual(try repo.totalReflectionCount(), 1)
        XCTAssertEqual(try repo.streak(today: "2026-11-21").current, 1, "another account's days never join the streak")
        XCTAssertEqual(try repo.celebrate(today: "2026-11-21"), 1, "day one, not a streak milestone")
    }

    // MARK: Delete account (P338, r2 with Audit D1–D4)

    private func backupList() -> [KeyVault.Backup] {
        guard case .backups(let list) = account.backups else { XCTFail("backups unreadable"); return [] }
        return list
    }

    /// Acceptance 1: no key item or backup for that key remains, the journal
    /// is gone, and nothing is left to restore. Backups go first, then the
    /// key, then the journal.
    func testDeleteAccountDeletesBackupsThenKeyThenJournal() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey()
        try insert("mine", on: "2026-11-20", owner: pub)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 1))
        XCTAssertNil(primary)
        XCTAssertEqual(account.state, .guest)
        XCTAssertEqual(try store.container!.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 0, "every reflection deleted")
        XCTAssertEqual(account.backups, .backups([]), "nothing for I've used Grateful Day before to restore")
        XCTAssertEqual(keychain.deleteLog.map { $0.hasPrefix(KeyVault.backupService) }, [true, false], "backup first, then the key")
    }

    /// D2: every backup of the key is deleted, and another account's backup
    /// is left alone.
    func testDeleteAccountDeletesEveryBackupOfTheKeyOnly() throws {
        let otherSecret = try newSecret()
        let otherBackup = try KeyVault(keychain: keychain).saveBackup(otherSecret)
        let pub = try account.createKey(context: context)
        try account.backUpKey(); try account.backUpKey(); try account.backUpKey()
        XCTAssertEqual(backupList().filter { $0.pubkey == pub }.count, 3)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 3))
        XCTAssertEqual(backupList(), [otherBackup], "only the other account's backup remains")
    }

    /// A signed-out account has no key here, but its backups are still the
    /// account's and are deleted.
    func testDeleteAccountWhenSignedOutDeletesTheAccountsBackups() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey()
        XCTAssertEqual(account.signOut(context: context), .signedOut)
        XCTAssertEqual(account.state, .signedOut(pubkey: pub))
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 1))
        XCTAssertEqual(account.backups, .backups([]))
    }

    /// Acceptance 2 and D2/D3: with one backup failing, all are attempted,
    /// the counts are right, nothing else is deleted, and the retry's
    /// messages still count the backups deleted the first time.
    func testOneFailingBackupStopsBeforeTheKeyAndCountsCarryAcrossRetries() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey(); try account.backUpKey(); try account.backUpKey()
        try insert("mine", on: "2026-11-20", owner: pub)
        let stuck = backupList()[1].account
        keychain.failDelete[stuck] = errSecInteractionNotAllowed

        let first = account.removeAccountAndData(context: context, store: store)
        XCTAssertEqual(first, .backupsNotDeleted(deleted: 2, total: 3))
        XCTAssertEqual(keychain.deleteLog.filter { $0.hasPrefix(KeyVault.backupService) }.count, 3, "all attempted")
        XCTAssertNotNil(primary, "the key isn't touched")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 1, "the journal isn't touched")
        XCTAssertEqual(account.state, .connected(pubkey: pub))

        // Retry: the stuck one still fails. 2 of 3, not 0 of 1.
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .backupsNotDeleted(deleted: 2, total: 3))

        // Retry: it goes now, but the key delete fails. The message must
        // say backups were deleted, never "nothing has been deleted".
        keychain.failDelete = [KeyVault.primaryAccount: errSecInternalError]
        let third = account.removeAccountAndData(context: context, store: store)
        XCTAssertEqual(third, .keyDeleteFailed(backupsDeleted: 3))
        XCTAssertEqual(account.backups, .backups([]))

        // A retry with no backups left still counts the earlier ones.
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteFailed(backupsDeleted: 3))

        keychain.failDelete = [:]
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 3))
        XCTAssertNil(primary)
        XCTAssertEqual(try store.container!.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 0)
    }

    /// Audit #69 finding 1 (r2 item 5): backups deleted, key delete failed,
    /// relaunch, retry with no backups left. The count survives the
    /// relaunch, so the message never says nothing was deleted.
    func testBackupCountSurvivesARelaunch() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey(); try account.backUpKey()
        try insert("mine", on: "2026-11-20", owner: pub)
        keychain.failDelete[KeyVault.primaryAccount] = errSecInternalError
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteFailed(backupsDeleted: 2))

        relaunch()
        XCTAssertEqual(account.state, .connected(pubkey: pub))
        XCTAssertEqual(account.backups, .backups([]), "nothing left to delete")
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteFailed(backupsDeleted: 2),
                       "not 0, so not \"Nothing has been deleted\"")

        keychain.failDelete = [:]
        relaunch()
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 2))
        XCTAssertNil(defaults.object(forKey: AccountModel.deletedBackupsCountKey), "cleared once the key is deleted")
        XCTAssertNil(defaults.object(forKey: AccountModel.deletedBackupsPubkeysKey))
    }

    /// A state that names no account (locked) keeps the saved count for its
    /// .blocked message; a different account's removal starts from zero.
    func testSavedCountIsKeptWhileLockedAndResetForAnotherAccount() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey()
        keychain.failDelete[KeyVault.primaryAccount] = errSecInternalError
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteFailed(backupsDeleted: 1))

        keychain.forcedRead = .locked
        relaunch()
        XCTAssertEqual(account.state, .locked)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .blocked(backupsDeleted: 1))
        keychain.forcedRead = nil

        // The account changes: its key is replaced by another one.
        keychain.failDelete = [:]
        XCTAssertEqual(KeyVault(keychain: keychain).deletePrimary(), .deleted)
        let other = try newSecret()
        _ = try KeyVault(keychain: keychain).savePrimaryVerified(other)
        relaunch()
        guard case .mismatch(let keyPub, let markerPub) = account.state else { return XCTFail("\(account.state)") }
        XCTAssertEqual(markerPub, pub)
        XCTAssertNotEqual(keyPub, pub)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 0),
                       "a different set of accounts starts from zero")
        XCTAssertNil(defaults.object(forKey: AccountModel.deletedBackupsCountKey))
    }

    func testEveryBackupFailingDeletesNothing() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey(); try account.backUpKey()
        try insert("mine", on: "2026-11-20", owner: pub)
        for b in backupList() { keychain.failDelete[b.account] = errSecInteractionNotAllowed }
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .backupsNotDeleted(deleted: 0, total: 2))
        XCTAssertNotNil(primary)
        XCTAssertEqual(backupList().count, 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 1)
    }

    func testKeyDeleteFailureWithNoBackupsDeletesNothing() throws {
        let pub = try account.createKey(context: context)
        try insert("mine", on: "2026-11-20", owner: pub)
        keychain.failDelete[KeyVault.primaryAccount] = errSecInternalError
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteFailed(backupsDeleted: 0))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 1, "nothing deleted")
        XCTAssertEqual(account.state, .connected(pubkey: pub))
    }

    func testKeyDeleteUnconfirmedAfterBackupsKeepsTheJournal() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey()
        try insert("mine", on: "2026-11-20", owner: pub)
        // The key's re-read after its delete can't be confirmed; backup
        // reads are unaffected.
        keychain.forcedReadFor[KeyVault.primaryAccount] = .locked
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .keyDeleteUnconfirmed(backupsDeleted: 1))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 1)
        XCTAssertEqual(account.state, .connected(pubkey: pub), "kept, so Try again re-runs it")
    }

    /// Acceptance 4 (D1/D4): an unreadable backup list stops before anything
    /// is deleted, and Delete anyway completes the rest.
    func testUnavailableBackupListNeedsDeleteAnyway() throws {
        let pub = try account.createKey(context: context)
        try insert("mine", on: "2026-11-20", owner: pub)
        keychain.accountsFail = true
        XCTAssertEqual(account.backups, .unavailable)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .backupsUnavailable)
        XCTAssertNotNil(primary, "nothing deleted")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<JournalEntry>()), 1)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store, withoutBackupCheck: true), .removed(backupsDeleted: 0))
        XCTAssertNil(primary)
        XCTAssertEqual(try store.container!.mainContext.fetchCount(FetchDescriptor<JournalEntry>()), 0)
    }

    /// D4: a backup that can't be read is skipped and counted; the readable
    /// ones are deleted, and the skipped one is left (the screen says so).
    func testSkippedBackupIsCountedAndLeft() throws {
        let pub = try account.createKey(context: context)
        try account.backUpKey(); try account.backUpKey()
        let unreadable = backupList()[0].account
        keychain.forcedReadFor[unreadable] = .failed(errSecDecode)
        XCTAssertEqual(backupList().count, 1)
        XCTAssertEqual(account.skippedBackups, 1)
        XCTAssertEqual(account.removeAccountAndData(context: context, store: store), .removed(backupsDeleted: 1))
        XCTAssertNotNil(keychain.item(service: KeyVault.backupService, account: unreadable, sync: true), "skipped, not deleted")
        _ = pub
    }

    /// Acceptance 3: each result shows its row of the r2 failure table, and
    /// no message says nothing was deleted after a deletion.
    func testEachResultShowsItsMessage() {
        func text(_ r: AccountModel.RemoveResult) -> String? {
            switch RemoveDataView.outcome(r) {
            case .retryable(let t, let flow): XCTAssertEqual(flow, .remove, "Try again reopens Delete account"); return t
            case .message(let t): return t
            case .closed, .connected: return nil
            }
        }
        let table: [(AccountModel.RemoveResult, String?)] = [
            (.removed(backupsDeleted: 2), nil),
            (.backupsNotDeleted(deleted: 0, total: 2), "Your key's backups couldn't be deleted, so nothing has been deleted."),
            (.backupsNotDeleted(deleted: 1, total: 3), "1 of 3 backups of your key were deleted. Nothing else has been deleted yet."),
            (.keyDeleteFailed(backupsDeleted: 2), "Your key's backups were deleted, but your journal key is still on this iPhone. Your reflections haven't been deleted."),
            (.keyDeleteUnconfirmed(backupsDeleted: 2), "Your key's backups were deleted. We couldn't confirm your journal key was removed from this iPhone. Your reflections haven't been deleted."),
            (.keyDeleteFailed(backupsDeleted: 0), "Couldn't delete everything just now. Nothing has been deleted."),
            (.keyDeleteUnconfirmed(backupsDeleted: 0), AccountCopy.removeUnconfirmed),
            (.journalNotRemoved(backupsDeleted: 1), "Your journal key and its backups were deleted, but the reflections on this iPhone couldn't be deleted yet."),
            (.journalNotRemoved(backupsDeleted: 0), "Your journal key was deleted, but the reflections on this iPhone couldn't be deleted yet."),
            (.blocked(backupsDeleted: 0), "Couldn't delete everything just now. Nothing has been deleted."),
        ]
        for (result, expected) in table { XCTAssertEqual(text(result), expected, "\(result)") }
        let afterDeletion: [AccountModel.RemoveResult] = [
            .backupsNotDeleted(deleted: 1, total: 2), .keyDeleteFailed(backupsDeleted: 1),
            .keyDeleteUnconfirmed(backupsDeleted: 1), .journalNotRemoved(backupsDeleted: 1),
            .journalNotRemoved(backupsDeleted: 0), .blocked(backupsDeleted: 1),
        ]
        for r in afterDeletion {
            XCTAssertFalse(text(r)?.lowercased().contains("nothing has been deleted") ?? true, "\(r)")
        }
    }

    /// Approved wording about old entries, word for word
    /// (OUTBOX/GRATEFUL_DAY_OLD_ENTRIES_COPY_2026_12_15.md).
    func testOldEntriesCopy() {
        XCTAssertEqual(AccountCopy.connectHeading, "Connect an account")
        XCTAssertEqual(AccountCopy.backupBody, "Your journal key opens your private reflections. If this iPhone is lost and there's no backup, they can't be opened again, even if they're still saved to your account. We can keep a copy of your journal key in iCloud Keychain. Anyone who can sign in to your Apple account on a trusted device could restore it.")
        XCTAssertEqual(AccountCopy.removeStaysHeading, "This doesn't delete:")
        XCTAssertEqual(AccountCopy.removeStays.last, "If you've saved your journal key somewhere else, or use it on the web or in another app, the account still works there, with any of your journal that relays still have.")
        XCTAssertEqual(AccountCopy.removeOnlyFullCopy, "This iPhone may have the only full copy of your journal. Relays can drop old entries, so your journal key may not bring everything back.")
        XCTAssertEqual(AccountCopy.removeSaveKeyFirst, "To keep the account, save your journal key first in Account › Advanced.")
    }

    /// The Delete account screen in each state that offers it: the relay
    /// warning always shows, and the line that points to Account › Advanced
    /// shows only while connected, when Advanced is there.
    func testDeleteScreenPointsToAdvancedOnlyWhenConnected() throws {
        let pub = try account.createKey(context: context)
        XCTAssertEqual(account.state, .connected(pubkey: pub))
        XCTAssertEqual(RemoveDataView.keepLines(for: account.state), [AccountCopy.removeOnlyFullCopy, AccountCopy.removeSaveKeyFirst])

        let stored = try XCTUnwrap(primary)
        let key = keychain.items.first { $0.value.data == stored.data }!.key
        keychain.items[key] = nil
        relaunch()
        XCTAssertEqual(account.state, .keyMissing(pubkey: pub))
        XCTAssertEqual(RemoveDataView.keepLines(for: account.state), [AccountCopy.removeOnlyFullCopy])

        let other = try newSecret()
        keychain.items[key] = .init(data: other, accessibility: stored.accessibility)
        relaunch()
        XCTAssertEqual(account.state, .mismatch(keyPubkey: pubkey(other), markerPubkey: pub))
        XCTAssertEqual(RemoveDataView.keepLines(for: account.state), [AccountCopy.removeOnlyFullCopy])

        keychain.items[key] = stored
        relaunch()
        XCTAssertEqual(account.signOut(context: context), .signedOut)
        XCTAssertEqual(account.state, .signedOut(pubkey: pub))
        XCTAssertEqual(RemoveDataView.keepLines(for: account.state), [AccountCopy.removeOnlyFullCopy])
    }

    func testCopyCountsAndPlurals() {
        XCTAssertEqual(AccountCopy.removeDeletesReflections(unsaved: 0), "Every reflection on this iPhone")
        XCTAssertEqual(AccountCopy.removeDeletesReflections(unsaved: 1), "Every reflection on this iPhone. 1 hasn't been saved to your account and will be lost.")
        XCTAssertEqual(AccountCopy.removeDeletesReflections(unsaved: 4), "Every reflection on this iPhone. 4 haven't been saved to your account and will be lost.")
        XCTAssertEqual(AccountCopy.removeSecond(0), "Permanently delete your account?")
        XCTAssertEqual(AccountCopy.removeSecond(1), "Permanently delete your account and 1 reflection?")
        XCTAssertEqual(AccountCopy.removeSecond(5), "Permanently delete your account and 5 reflections?")
        XCTAssertEqual(AccountCopy.removeBackupsSkipped(1), "1 key backup couldn't be checked, so it won't be deleted and could restore this account.")
        XCTAssertEqual(AccountCopy.removeBackupsSkipped(2), "2 key backups couldn't be checked, so they won't be deleted and could restore this account.")
        XCTAssertEqual(AccountCopy.remove, "Delete account")
    }

    func testUnsavedCountIncludesEveryUnsyncedRow() throws {
        let pub = try account.createKey(context: context)
        try insert("mine", on: "2026-11-20", owner: pub)
        try insert("guest", on: "2026-11-21", owner: nil)
        try insert("other", on: "2026-11-22", owner: "aa")
        let repo = JournalRepository(context: context, activeOwner: pub)
        XCTAssertEqual(try repo.unsavedReflectionCount(), 3)
        try context.fetch(FetchDescriptor<JournalEntry>()).first { $0.notesText == "mine" }!.syncStateRaw = SyncState.synced.rawValue
        XCTAssertEqual(try repo.unsavedReflectionCount(), 2)
    }
}

/// Seth's M5a requirement 3: a failed migration never replaces the journal.
@MainActor
final class MigrationFailureTests: XCTestCase {
    @Model final class Unknown {
        var x: Int = 0
        var text: String = ""
        init(x: Int, text: String) { self.x = x; self.text = text }
    }

    /// M5a rule 3: a failed migration never replaces or changes the journal.
    /// D10 (Audit's definition, Chief P214): "changes" means the data or the
    /// file's identity, read through SQLite from copies, not raw bytes. A
    /// byte difference with the same data is SQLite bookkeeping; it is
    /// logged, never asserted.
    func testFailedMigrationLeavesTheStoreUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let location = StoreLocation(directory: root.appendingPathComponent("Store", isDirectory: true))
        _ = try location.prepare()
        let storeURL = location.storeURL
        do {
            // A store whose model matches no version in the migration plan,
            // with two distinct rows for the data check to compare.
            let s = Schema([Unknown.self])
            let c = try ModelContainer(for: s, configurations: ModelConfiguration(schema: s, url: storeURL, cloudKitDatabase: .none))
            c.mainContext.insert(Unknown(x: 1, text: "first"))
            c.mainContext.insert(Unknown(x: 2, text: "second"))
            try c.mainContext.save()
        }
        // Setup finishes writing before "before" is taken: the container is
        // gone, and its WAL is checkpointed into the main file and emptied.
        try StoreSnapshot.checkpoint(storeURL: storeURL)
        let walSize = (try? FileManager.default.attributesOfItem(atPath: StoreSnapshot.url(storeURL, "-wal").path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(walSize, 0, "setup's WAL is empty before the snapshot")
        let before = try StoreSnapshot(storeURL: storeURL)
        XCTAssertTrue(before.logical.contains { $0.hasPrefix("row ZUNKNOWN ") }, "the setup rows are in the dump")

        do {
            let store = JournalStore(location: location)
            store.openIfPossible(protectedDataAvailable: true)
            guard case .failed = store.state else { return XCTFail("expected the failed state, got \(store.state)") }
            XCTAssertNil(store.container, "never an empty journal")
        }
        let after = try StoreSnapshot(storeURL: storeURL)

        // Diagnostics: offsets and sizes only, never row text.
        for suffix in StoreSnapshot.suffixes where before.bytes[suffix] != after.bytes[suffix] {
            let a = before.bytes[suffix] ?? nil, b = after.bytes[suffix] ?? nil
            let offsets = (a != nil && b != nil) ? StoreSnapshot.differingOffsets(a!, b!) : []
            print("D10-BYTES file=journal.store\(suffix) before=\(a.map { "\($0.count)" } ?? "missing") after=\(b.map { "\($0.count)" } ?? "missing") offsets=\(offsets) headerOnly=\(!offsets.isEmpty && offsets.allSatisfy { $0 < 100 })")
        }
        print("D10-LOGICAL \(before.logical == after.logical ? "same" : "differ")")
        print("D10-INODE \(before.inode == after.inode ? "same" : "differ")")

        XCTAssertNotNil(after.inode, "the store file is still there")
        XCTAssertEqual(after.inode, before.inode, "the store file is the same file, not a replacement")
        XCTAssertTrue(after.logical == before.logical, "the journal's data is unchanged (schema, rows, Core Data metadata, user_version); not printed, so no row text reaches the log")
    }
}

/// Audit M4 L1: rapid time changes end with the last pick scheduled.
@MainActor
final class ReminderSerializationTests: XCTestCase {
    final class SlowScheduler: NotificationScheduling, @unchecked Sendable {
        var scheduled: [Int] = []
        func requestAuthorization() async -> Bool { true }
        func isAuthorized() async -> Bool { true }
        func scheduleDaily(hour: Int, minute: Int, title: String, body: String) async throws {
            try? await Task.sleep(for: .milliseconds(30))
            scheduled.append(hour)
        }
        func cancelDaily() async {}
    }

    func testRapidTimeChangesScheduleTheLastPick() async {
        let scheduler = SlowScheduler()
        let model = ReminderModel(defaults: UserDefaults(suiteName: "t-\(UUID().uuidString)")!, scheduler: scheduler)
        func time(_ h: Int) -> Date { Calendar.current.date(from: DateComponents(hour: h, minute: 0))! }
        await model.turnOn(at: time(7))
        model.requestChange(to: time(8))
        model.requestChange(to: time(9))
        let last = model.requestChange(to: time(10))
        await last.value
        XCTAssertEqual(scheduler.scheduled.last, 10)
        XCTAssertEqual(model.hour, 10)
    }
}
