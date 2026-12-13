import Foundation
import NostrCore

/// A post that may be shown. Screens take this type and never a raw event.
///
/// It can't be made outside this module. A journal entry only becomes one
/// through `EntryGate`, whichever screen asks for it (Audit P1).
public struct PublicPost: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        /// A public journal entry. `day` is the journaled date, `YYYY-MM-DD`.
        case journalEntry(day: String)
        /// A kind 1 note.
        case note
        /// A NIP-22 comment on a journal entry.
        case comment
    }

    public let source: Source
    let verified: VerifiedEvent

    init(_ verified: VerifiedEvent, source: Source) {
        self.verified = verified
        self.source = source
    }

    public var id: String { verified.id }
    public var author: String { verified.author }
    public var createdAt: Int { verified.createdAt }
    public var content: String { verified.event.content }

    /// The entry's address, or nil for notes and comments.
    public var entryAddress: EntryAddress? {
        guard case .journalEntry(let day) = source else { return nil }
        return EntryAddress(author: author, day: day)
    }
}
