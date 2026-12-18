import Foundation
import NostrCore

/// An event whose ID and signature have been checked. Every rule in this
/// module takes this type, so nothing a relay sends can skip the check (U1).
///
/// The only question asked here is "did this author sign exactly this?".
/// Size, date and format are separate limits, applied later (C11): an event
/// that breaks them can still be the newest version of a journal entry.
public struct VerifiedEvent: Hashable, Sendable {
    public let event: NostrEvent

    public init?(_ event: NostrEvent) {
        guard HexID.isValid(event.id), HexID.isValid(event.pubkey), event.isValid else { return nil }
        self.event = event
    }

    public var id: String { event.id }
    public var author: String { event.pubkey }
    public var createdAt: Int { event.createdAt }
    public var kind: Int { event.kind }

    // The ID is a hash of everything but the signature.
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The second item of every tag with this name.
    func values(_ name: String) -> [String] {
        event.tags.compactMap { $0.count > 1 && $0[0] == name ? $0[1] : nil }
    }
}

enum HexID {
    /// 64 lowercase hex characters, the only form NIP-01 allows.
    static func isValid(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
}

/// Limits on what may be shown. For journal entries they apply only after the
/// newest version has been chosen.
public struct DisplayLimits: Sendable {
    /// Content and tags together, in UTF-8 bytes.
    public var maxBytes = 65_536
    /// How far ahead of `now` a post may be dated, in seconds.
    public var maxSecondsAhead = 15 * 60
    /// Replies kept in one thread.
    public var maxReplies = 500

    public init() {}

    func isOversized(_ e: VerifiedEvent) -> Bool {
        var bytes = e.event.content.utf8.count
        for tag in e.event.tags {
            for item in tag { bytes += item.utf8.count }
            if bytes > maxBytes { return true }
        }
        return bytes > maxBytes
    }

    func isDatedAhead(_ e: VerifiedEvent, now: Int) -> Bool {
        e.createdAt > now && e.createdAt - now > maxSecondsAhead
    }
}
