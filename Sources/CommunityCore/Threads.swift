import Foundation
import NostrCore

/// A post's replies: one flat list, oldest first. Nothing here recurses, so a
/// long chain of replies costs no more than a short one.
public struct ReplyThread: Equatable, Sendable {
    public struct Reply: Equatable, Sendable, Identifiable {
        public let post: PublicPost
        /// The reply this one answers, or nil when it answers the post itself.
        /// It may not be in the list, if it was deleted or never arrived.
        public let parentID: String?
        public var id: String { post.id }
    }

    public let replies: [Reply]
    /// True when there were more than `DisplayLimits.maxReplies`.
    public let isCut: Bool

    /// The thread under `post`, from whatever the relays returned. Comments
    /// (kind 1111) answer journal entries and kind 1 replies answer notes,
    /// never the other way round (NIP-22).
    public init(under post: PublicPost, from events: some Sequence<VerifiedEvent>, deletions: Deletions, now: Int,
                limits: DisplayLimits = DisplayLimits()) {
        var seen: Set<String> = [post.id]
        var found: [Reply] = []
        for e in events where seen.insert(e.id).inserted {
            guard NoteRules.isReadable(e, deletions: deletions, now: now, limits: limits) else { continue }
            if let address = post.entryAddress {
                guard let parent = CommentReference(e, on: address, id: post.id) else { continue }
                found.append(Reply(post: PublicPost(e, source: .comment), parentID: parent.commentID))
            } else if post.source == .note {
                guard e.kind == 1, NoteReferences.isReply(e, to: post.id) else { continue }
                let parent = NoteReferences(e)?.parent
                found.append(Reply(post: PublicPost(e, source: .note), parentID: parent == post.id ? nil : parent))
            }
        }
        found.sort { ($0.post.createdAt, $0.id) < ($1.post.createdAt, $1.id) }
        isCut = found.count > limits.maxReplies
        replies = Array(found.prefix(limits.maxReplies))
    }
}

/// The notes a kind 1 reply points at (NIP-10), with or without markers.
public struct NoteReferences: Equatable, Sendable {
    public let root: String
    /// The note being answered directly; the root itself for a direct reply.
    public let parent: String

    /// Nil when the note isn't a reply: no `e` tags, or only mentions.
    public init?(_ e: VerifiedEvent) {
        let tags = Self.eventTags(e)
        if tags.contains(where: { Self.marker($0) != nil }) {
            let root = tags.first { Self.marker($0) == "root" }
            let reply = tags.first { Self.marker($0) == "reply" }
            guard let first = root ?? reply, let last = reply ?? root else { return nil }
            self.root = first[1]
            self.parent = last[1]
        } else {
            guard let first = tags.first, let last = tags.last else { return nil }
            self.root = first[1]
            self.parent = last[1]
        }
    }

    public init?(_ post: PublicPost) {
        guard post.source == .note else { return nil }
        self.init(post.verified)
    }

    /// The website's `isNip10Reply`: marked `root` or `reply`, or, when the
    /// note uses no markers at all, any mention of it in an `e` tag.
    static func isReply(_ e: VerifiedEvent, to id: String) -> Bool {
        let tags = eventTags(e)
        let marked = tags.contains { marker($0) != nil }
        return tags.contains { $0[1] == id && (!marked || ["root", "reply"].contains(marker($0))) }
    }

    /// `e` tags that hold a real event ID.
    private static func eventTags(_ e: VerifiedEvent) -> [[String]] {
        e.event.tags.filter { $0.count > 1 && $0[0] == "e" && HexID.isValid($0[1]) }
    }

    /// The marker, if the fourth item is one. Older notes put the author's
    /// key there instead.
    private static func marker(_ tag: [String]) -> String? {
        guard tag.count > 3, ["root", "reply", "mention"].contains(tag[3]) else { return nil }
        return tag[3]
    }
}

/// A NIP-22 comment on a journal entry: its root (`A`) must be this entry,
/// and it answers either the entry (`a`) or another comment (`e`).
private struct CommentReference {
    /// Nil when the comment answers the entry itself.
    let commentID: String?

    init?(_ e: VerifiedEvent, on address: EntryAddress, id: String) {
        guard e.kind == 1111, e.values("A").contains(address.coordinate) else { return nil }
        let parent = e.event.tagValue("e")
        if e.event.tagValue("a") == address.coordinate || parent == id || (parent != nil && e.event.tagValue("k") == "\(EntryAddress.kind)") {
            // Some apps name the entry only by ID. `k` says it's the entry
            // even when that ID is an earlier version's.
            commentID = nil
        } else if let parent, HexID.isValid(parent) {
            commentID = parent
        } else {
            return nil
        }
    }
}
