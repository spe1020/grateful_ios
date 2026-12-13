import Foundation
import NostrCore

/// Which kind 1 notes belong in the feed. The website's rules
/// (`taggedFeedUtils.ts` at b3489d1), plus the author's deletions, the size
/// limit and the future-date limit.
public struct NoteRules: Sendable {
    /// More `t` tags than this is spam.
    public static let maxHashtags = 8

    /// The website's list at b3489d1.
    public static let websiteTags: Set<String> = ["grateful", "gratefulchain", "thankful", "blessed", "faithstr", "biblestr"]

    /// The tags that let a note in. An input, because which ones Community
    /// uses is Seth's decision.
    public let tags: Set<String>
    public let limits: DisplayLimits

    public init(tags: Set<String>, limits: DisplayLimits = DisplayLimits()) {
        self.tags = tags
        self.limits = limits
    }

    /// The note as a feed post, or nil. Tags match exactly, as on the
    /// website. A reply needs one of the tags of its own, like any note.
    public func post(_ e: VerifiedEvent, deletions: Deletions, now: Int) -> PublicPost? {
        let hashtags = e.event.tags.filter { $0.first == "t" }
        guard hashtags.count <= Self.maxHashtags,
              hashtags.contains(where: { $0.count > 1 && tags.contains($0[1]) })
        else { return nil }
        return Self.readable(e, deletions: deletions, now: now, limits: limits)
    }

    /// Any kind 1 note that may be shown, tagged or not: replies and quotes.
    static func readable(_ e: VerifiedEvent, deletions: Deletions, now: Int, limits: DisplayLimits) -> PublicPost? {
        guard e.kind == 1, isReadable(e, deletions: deletions, now: now, limits: limits) else { return nil }
        return PublicPost(e, source: .note)
    }

    static func isReadable(_ e: VerifiedEvent, deletions: Deletions, now: Int, limits: DisplayLimits) -> Bool {
        TextChecks.isVisible(e.event.content) && !limits.isOversized(e) && !limits.isDatedAhead(e, now: now) && !deletions.removes(e)
    }
}

/// The feed's order, and one card per person per day.
public enum Feed {
    /// Newest first; ties go to the lowest ID, so the order never depends on
    /// which relay was faster. Repeats are dropped, and of two versions of
    /// the same entry only the newest stays.
    ///
    /// When someone has both a public entry and a Grateful Day note for the
    /// same day, only the entry is kept (Prep's spec §5).
    public static func merge(_ posts: some Sequence<PublicPost>) -> [PublicPost] {
        var seen = Set<String>()
        var days = Set<EntryAddress>()
        let unique = posts.sorted(by: newestFirst).filter { post in
            guard seen.insert(post.id).inserted else { return false }
            return post.entryAddress.map { days.insert($0).inserted } ?? true
        }
        var entries: [DayKey: [Int]] = [:]
        for post in unique {
            if let (key, published) = entryDay(post) { entries[key, default: []].append(published) }
        }
        return unique.filter { post in
            guard let key = sharedNoteDay(post), let midnights = entries[key] else { return true }
            // As Doubles: these numbers come from strangers, and Int could overflow.
            return !midnights.contains { abs(Double($0) - Double(post.createdAt)) < halfYear }
        }
    }

    private static func newestFirst(_ a: PublicPost, _ b: PublicPost) -> Bool {
        (b.createdAt, a.id) < (a.createdAt, b.id)
    }

    private struct DayKey: Hashable { let author: String; let dayOfYear: Int }

    /// A shared note carries the day of the year but not the year, so the
    /// entry has to be from within half a year of the note.
    private static let halfYear = 183.0 * 86_400

    private static func entryDay(_ post: PublicPost) -> (DayKey, Int)? {
        guard case .journalEntry = post.source,
              let day = post.verified.event.tagValue("day").flatMap({ Int($0) }),
              let published = post.verified.event.tagValue("published_at").flatMap({ Int($0) })
        else { return nil }
        return (DayKey(author: post.author, dayOfYear: day), published)
    }

    /// The day of a note made by "Share publicly": tagged `gratefulday`, with
    /// a `day` tag.
    private static func sharedNoteDay(_ post: PublicPost) -> DayKey? {
        guard post.source == .note, post.verified.values("t").contains("gratefulday"),
              let day = post.verified.event.tagValue("day").flatMap({ Int($0) })
        else { return nil }
        return DayKey(author: post.author, dayOfYear: day)
    }
}
