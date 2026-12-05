import Foundation
import NostrCore

/// What this iPhone remembers about public shares (spec r2 §5, Chief
/// P293/P294/P298, Audit F3/F4), per account and per day:
///
/// - `pending`: a signed kind 1 that hasn't been confirmed by a relay yet,
///   kept so that Try again resends the *same* event and can't post twice.
///   Its content is the day's plaintext, so it is treated like journal text.
/// - `shared`: when a share was confirmed and how many relays accepted it,
///   for "Shared publicly at…" and the "already shared" line.
struct ShareRecords: Codable, Equatable, Sendable {
    struct Pending: Codable, Equatable, Sendable {
        enum State: String, Codable, Sendable {
            /// Nothing was sent, or every relay answered OK false.
            case notPosted
            /// The event was on its way when this was written. Read after a
            /// kill or relaunch, it means "may have been posted".
            case sending
            /// Sent, with no OK true: it may have been posted.
            case unconfirmed
        }
        /// Stored exactly as signed: a retry sends these bytes' event again.
        var event: NostrEvent
        /// The local day it shares (YYYY-MM-DD).
        var date: String
        var state: State
        /// Sticky: once any attempt may have reached a relay, a later attempt
        /// that sends nothing can't make "Nothing was posted" true again.
        var mayHaveBeenPosted: Bool

        /// What the person is told about it: anything that may have reached a
        /// relay is "may have been posted" (spec §5, Audit r2 note 2).
        var maybePosted: Bool { state != .notPosted || mayHaveBeenPosted }
        var attemptedAt: Date { Date(timeIntervalSince1970: TimeInterval(event.createdAt)) }
    }

    struct Shared: Codable, Equatable, Sendable {
        /// The note's `created_at`, the time other clients show.
        var at: Date
        var relayCount: Int
    }

    /// pubkey → date (YYYY-MM-DD) → record.
    var pending: [String: [String: Pending]] = [:]
    var shared: [String: [String: Shared]] = [:]

    func pending(owner: String, date: String) -> Pending? { pending[owner]?[date] }
    func shared(owner: String, date: String) -> Shared? { shared[owner]?[date] }

    /// The account's newest pending share, for the line Today shows after a
    /// relaunch. Only the account it belongs to ever sees it.
    func newestPending(owner: String) -> Pending? {
        pending[owner]?.values.max { ($0.event.createdAt, $0.date) < ($1.event.createdAt, $1.date) }
    }

    mutating func setPending(_ record: Pending) {
        pending[record.event.pubkey, default: [:]][record.date] = record
    }

    mutating func removePending(owner: String, date: String) {
        pending[owner]?[date] = nil
        if pending[owner]?.isEmpty == true { pending[owner] = nil }
    }

    mutating func setShared(owner: String, date: String, _ mark: Shared) {
        shared[owner, default: [:]][date] = mark
    }

    mutating func forget(owner: String) {
        pending[owner] = nil
        shared[owner] = nil
    }
}

/// The file the records live in (Chief P298, N3; Audit F3).
///
/// - Its own file, `shares.json`, in the journal's `Store/` directory: never
///   UserDefaults, never the journal store (SwiftData), never a relay.
/// - Complete file protection, the journal store's class, on every write.
/// - Excluded from iCloud and iPhone backups: `Store/` is excluded (re-applied
///   on every open and foreground), and the file is marked too.
/// - "Remove account and local data" deletes `Store/`, and with it this file.
///
/// Nothing here logs the records' contents.
struct ShareRecordStore: Sendable {
    let directory: URL
    /// Deletes a file. Injectable so a test can force a failed delete.
    var removeFile: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    init(directory: URL, removeFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.directory = directory
        self.removeFile = removeFile
    }
    var fileURL: URL { directory.appendingPathComponent(Self.fileName, isDirectory: false) }
    static let fileName = "shares.json"

    static var standard: ShareRecordStore { ShareRecordStore(directory: StoreLocation.standard.directory) }

    /// The records, or empty when there's no file yet. Throws when the file
    /// exists but can't be read (locked, damaged): never read as "nothing".
    func load() throws -> ShareRecords {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return ShareRecords() }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(ShareRecords.self, from: data)
    }

    func save(_ records: ShareRecords) throws {
        if records == ShareRecords() {
            // Nothing left to keep: don't leave a file behind.
            if FileManager.default.fileExists(atPath: fileURL.path) { try removeFile(fileURL) }
            return
        }
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
        }
        let data = try JSONEncoder().encode(records)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        // An atomic write makes a new file: mark it again, and set the class
        // explicitly in case the write option didn't carry.
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: fileURL.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = fileURL
        try url.setResourceValues(values)
    }

    /// Read, change and write back in one step.
    @discardableResult
    func update(_ change: (inout ShareRecords) -> Void) throws -> ShareRecords {
        var records = try load()
        change(&records)
        try save(records)
        return records
    }

    /// Sign-out or account removal: everything kept for `owner` goes (§5).
    ///
    /// The file holds every account's records, and an account switch keeps
    /// the others' (P299), so a readable file loses only `owner`'s. A file
    /// that can't be read or decoded is deleted whole (Chief F4, Audit): it
    /// may hold `owner`'s note text, and nothing else can read it either.
    /// Returns false, and logs, when `owner`'s records may still be on disk.
    @discardableResult
    func forget(owner: String) -> Bool {
        let records: ShareRecords
        do {
            records = try load()
        } catch {
            StorageLog.error("Share records unreadable; deleting the file", error: error)
            do {
                try removeFile(fileURL)
                return true
            } catch {
                StorageLog.error("Deleting the unreadable share records failed", error: error)
                return false
            }
        }
        var left = records
        left.forget(owner: owner)
        guard left != records else { return true }
        do {
            try save(left)
            return true
        } catch {
            StorageLog.error("Removing the account's share records failed", error: error)
            return false
        }
    }
}
