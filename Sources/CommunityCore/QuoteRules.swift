import Foundation
import NostrCore

/// What a quoted post may show. A quote of a journal entry never shows the
/// event it named: it goes through the same newest-version lookup as the feed,
/// so quoting an old public version can't bring it back (Audit P1).
public enum QuoteRules {
    public enum Outcome: Equatable, Sendable {
        case show(PublicPost)
        /// Look this entry up, then ask `EntryGate`.
        case lookUp(EntryAddress)
        /// "Post unavailable".
        case unavailable
    }

    /// `found` is the event fetched for `reference`, if any. One that isn't
    /// what was asked for is refused, and so is every kind but 1 and 36669.
    public static func resolve(_ reference: NostrReference, found: VerifiedEvent?, deletions: Deletions, now: Int,
                               limits: DisplayLimits = DisplayLimits()) -> Outcome {
        switch reference {
        case .profile:
            return .unavailable
        case .address(let kind, let pubkey, let identifier):
            guard kind == EntryAddress.kind else { return .unavailable }
            return .lookUp(EntryAddress(author: pubkey, day: identifier))
        case .event(let id):
            guard let found, found.id == id else { return .unavailable }
            if let address = EntryAddress(of: found) { return .lookUp(address) }
            guard let post = NoteRules.readable(found, deletions: deletions, now: now, limits: limits) else { return .unavailable }
            return .show(post)
        }
    }
}
