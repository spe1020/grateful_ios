import Foundation
import NostrCore

/// Reaction counts for one post (NIP-25, kind 7), counted as the website does
/// (`reactionUtils.ts` at b3489d1): one per person per emoji.
public struct ReactionCounts: Equatable, Sendable {
    /// The website's five, in order.
    public static let emoji = ["\u{1F64F}", "\u{1F331}", "\u{2728}", "\u{1FAC2}", "\u{2764}\u{FE0F}"]

    /// People per emoji, in `emoji`'s order.
    public let counts: [Int]
    /// People whose reaction isn't one of the five. Dislikes aren't counted.
    public let others: Int

    public init(for post: PublicPost, from events: some Sequence<VerifiedEvent>, deletions: Deletions) {
        let keys = Self.emoji.map(Self.normalized)
        var people = [Set<String>](repeating: [], count: keys.count)
        var other = Set<String>()
        for e in events where e.kind == 7 && Self.targets(e, post) && !deletions.removes(e) {
            let reaction = Self.normalized(e.event.content)
            if reaction == "-" { continue }
            if let i = keys.firstIndex(of: reaction) {
                people[i].insert(e.author)
            } else {
                other.insert(e.author)
            }
        }
        counts = people.map(\.count)
        others = other.count
    }

    /// Entries are matched by address, so reactions to an earlier version
    /// still count; notes by ID.
    private static func targets(_ e: VerifiedEvent, _ post: PublicPost) -> Bool {
        if let address = post.entryAddress { return e.values("a").contains(address.coordinate) }
        return e.values("e").contains(post.id)
    }

    /// Trimmed, without U+FE0F, so ❤ and ❤️ are the same reaction.
    private static func normalized(_ content: String) -> String {
        var scalars = content.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
        scalars.removeAll { $0.value == 0xFE0F }
        return String(scalars)
    }
}
