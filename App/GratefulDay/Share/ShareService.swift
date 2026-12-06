import Foundation
import Observation
import NostrCore
import GratefulDayCore

/// "Share publicly…": signs the previewed note once, keeps it as a pending
/// record, and sends it to the account's write relays (spec r2 §4–5, P300).
///
/// - Nothing is sent without a tap: `share` runs only from the sheet's
///   Share publicly, `retry` only from a Try again. Nothing runs at launch,
///   nothing is queued, and a failed share never sends later on its own.
/// - The account is captured when the person confirms: the note is signed
///   with that account's key and sent only while `isCurrent()` still holds,
///   checked again right before anything is sent.
/// - Relays: the account's kind 10002 write relays, read fresh for each
///   attempt with the journal's rules (`RelaySet`). Unknown means nothing is
///   sent.
/// - It never writes the journal: no kind 36669 is built, changed, signed or
///   sent here, and nothing goes into the journal store.
@MainActor
@Observable
final class ShareService {
    /// An attempt is running. The sheet and the Today line disable their
    /// buttons; a second attempt can't start.
    private(set) var isSending = false
    /// Bumped on every change to the records, so views redraw.
    private(set) var version = 0

    private let records: ShareRecordStore
    private let fetcher: RelayFetcher
    private let sender: ShareSender
    var now: () -> Date = { .now }

    init(records: ShareRecordStore = .standard, transport: RelayTransport = WebSocketTransport()) {
        self.records = records
        fetcher = RelayFetcher(transport: transport)
        sender = ShareSender(transport: transport)
    }

    init(records: ShareRecordStore, fetcher: RelayFetcher, sender: ShareSender) {
        self.records = records
        self.fetcher = fetcher
        self.sender = sender
    }

    // MARK: Reading

    /// The records, or nil when the file can't be read.
    func current() -> ShareRecords? {
        let v = version
        if let cached, cachedVersion == v { return cached }
        let loaded = try? records.load()
        cached = loaded
        cachedVersion = v
        return loaded
    }
    /// Read once per `version`, not on every redraw while typing.
    @ObservationIgnored private var cached: ShareRecords?
    @ObservationIgnored private var cachedVersion = -1

    func shared(owner: String, date: String) -> ShareRecords.Shared? {
        current()?.shared(owner: owner, date: date)
    }

    func pending(owner: String, date: String) -> ShareRecords.Pending? {
        current()?.pending(owner: owner, date: date)
    }

    /// The pending share Today mentions after a relaunch: only the connected
    /// account's own.
    func newestPending(owner: String) -> ShareRecords.Pending? {
        current()?.newestPending(owner: owner)
    }

    // MARK: Actions

    /// Sign `preview.content` once with `secret`, keep it, and send it.
    /// `secret` must be `preview.owner`'s key, or nothing happens.
    func share(_ preview: SharePreview, secret: Data, isCurrent: @escaping @MainActor () -> Bool) async -> ShareOutcome {
        guard !isSending else { return .notPosted }
        isSending = true
        defer { isSending = false }
        guard isCurrent(), !Task.isCancelled else { return .notPosted }
        // S13: never sign a note that holds a secret key. The check runs on
        // the exact content that would be signed. Nothing about it is logged.
        guard !SecretKeyGuard.containsKey(preview.content, ownerPubkey: preview.owner) else { return .notPosted }
        let event: NostrEvent
        do {
            event = try ShareNote.template(dayOfYear: preview.dayOfYear, content: preview.content)
                .signed(privateKey: secret, createdAt: Int(now().timeIntervalSince1970))
        } catch {
            StorageLog.error("Signing the shared note failed", error: error)
            return .notPosted
        }
        guard event.pubkey == preview.owner else { return .notPosted }
        // Kept before anything is sent. If it can't be kept, nothing is sent:
        // a retry must never be able to sign a second note.
        // Audit F2: an earlier note for this day that may have been posted
        // keeps "may have been posted" true for the day, whatever this one does.
        let earlierMaybePosted = pending(owner: preview.owner, date: preview.dateString)?.maybePosted ?? false
        let record = ShareRecords.Pending(event: event, date: preview.dateString, state: .notPosted,
                                          mayHaveBeenPosted: earlierMaybePosted)
        do {
            try records.update { $0.setPending(record) }
            version += 1
        } catch {
            StorageLog.error("Keeping the shared note failed", error: error)
            return .notPosted
        }
        return await deliver(record, isCurrent: isCurrent)
    }

    /// Try again: send the kept event again, unchanged (same id, so it can't
    /// post twice). Only for the account it belongs to.
    func retry(owner: String, date: String, isCurrent: @escaping @MainActor () -> Bool) async -> ShareOutcome? {
        guard !isSending, let record = pending(owner: owner, date: date), record.event.pubkey == owner else { return nil }
        isSending = true
        defer { isSending = false }
        guard isCurrent(), !Task.isCancelled else { return outcome(for: record, sent: .notPosted) }
        return await deliver(record, isCurrent: isCurrent)
    }

    /// Don't send: the kept event is deleted. It can't remove a note a relay
    /// already stored.
    func dontSend(owner: String, date: String) {
        change { $0.removePending(owner: owner, date: date) }
    }

    /// The day's reflection was deleted: its pending share goes too (§5).
    func reflectionDeleted(owner: String, date: String) {
        guard pending(owner: owner, date: date) != nil else { return }
        change { $0.removePending(owner: owner, date: date) }
    }

    /// A pending share whose day no longer has a reflection (deleted here or
    /// on another device) is dropped. `hasReflection` answers per date.
    func dropPending(owner: String, hasReflection: (String) -> Bool) {
        guard let dates = current()?.pending[owner]?.keys else { return }
        let gone = dates.filter { !hasReflection($0) }
        guard !gone.isEmpty else { return }
        change { records in for date in gone { records.removePending(owner: owner, date: date) } }
    }

    /// Records may have changed outside this service (sign-out, removal).
    func reload() { version += 1 }

    // MARK: Sending

    private func deliver(_ record: ShareRecords.Pending, isCurrent: @escaping @MainActor () -> Bool) async -> ShareOutcome {
        let owner = record.event.pubkey
        let bootstrap = RelaySet.defaultRead
        let lookup = RelaySet.lookup(await fetcher.fetch(RelayFilter(authors: [owner], kinds: [10002]), from: bootstrap),
                                     owner: owner, bootstrap: bootstrap)
        guard let write = RelaySet.from(lookup).write, !write.isEmpty else {
            SyncLog.note("share not sent", "write relays unknown")
            return finish(record, sent: .notPosted)
        }
        // The account and the screen are checked again right before sending.
        guard isCurrent(), !Task.isCancelled else {
            SyncLog.note("share not sent", "account, day or screen changed")
            return finish(record, sent: .notPosted)
        }
        // From here it may reach a relay: a kill now reads as "may have been posted".
        var sending = record
        sending.state = .sending
        do {
            try records.update { $0.setPending(sending) }
            version += 1
        } catch {
            StorageLog.error("Keeping the shared note failed", error: error)
            return outcome(for: record, sent: .notPosted)
        }
        let results = await sender.send(record.event, to: write)
        let sent = ShareOutcome.classify(results)
        SyncLog.note("share sent", "\(SyncLog.id(record.event.id)): accepted \(results.values.filter { $0 == .accepted }.count) of \(results.count)")
        return finish(record, sent: sent)
    }

    /// What this attempt means for the person, given earlier attempts.
    private func outcome(for record: ShareRecords.Pending, sent: ShareOutcome) -> ShareOutcome {
        // An earlier attempt may have landed: this one sending nothing
        // doesn't make "Nothing was posted" true.
        if sent == .notPosted, record.maybePosted { return .unconfirmed }
        return sent
    }

    private func finish(_ record: ShareRecords.Pending, sent: ShareOutcome) -> ShareOutcome {
        let result = outcome(for: record, sent: sent)
        let owner = record.event.pubkey
        change { records in
            switch result {
            case .shared(let count):
                records.removePending(owner: owner, date: record.date)
                records.setShared(owner: owner, date: record.date,
                                  .init(at: Date(timeIntervalSince1970: TimeInterval(record.event.createdAt)), relayCount: count))
            case .notPosted:
                var r = record
                r.state = .notPosted
                records.setPending(r)
            case .unconfirmed:
                var r = record
                r.state = .unconfirmed
                r.mayHaveBeenPosted = true
                records.setPending(r)
            }
        }
        return result
    }

    private func change(_ body: (inout ShareRecords) -> Void) {
        do {
            try records.update(body)
        } catch {
            StorageLog.error("Updating the share records failed", error: error)
        }
        version += 1
    }
}
