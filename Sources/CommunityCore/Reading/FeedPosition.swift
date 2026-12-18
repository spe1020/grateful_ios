import Foundation
import NostrCore

/// How far one relay has been read, for one kind of post.
///
/// Each relay has its own position. Moving all of them to the oldest post
/// found anywhere, as the website does, skips newer posts on busy relays.
struct FeedPosition: Sendable {
    enum Source: CaseIterable, Sendable { case entries, notes }

    let relay: String
    let source: Source
    /// The next page starts here. Everything later than this has been read.
    private(set) var until: Int
    private(set) var hasAnswered = false
    private(set) var hasEnded = false
    private(set) var hasFailed = false
    private var seen: Set<String> = []

    init(relay: String, source: Source, until: Int) {
        self.relay = relay
        self.source = source
        self.until = until
    }

    /// Whether posts older than `until` may still come from here.
    var isActive: Bool { !hasEnded && !hasFailed }

    /// `author` limits it to one person's posts.
    func filter(tags: Set<String>, author: String?) -> RelayFilter {
        let authors = author.map { [$0] }
        return switch source {
        case .entries: RelayFilter(kinds: [EntryAddress.kind], authors: authors, until: until, limit: 100)
        case .notes: RelayFilter(kinds: [1], authors: authors, tags: ["t": tags.sorted()], until: until, limit: 100)
        }
    }

    /// Lets a relay that failed be asked again, from where it was or from how
    /// far the feed has been shown: what it has above that comes too late.
    mutating func retry(from floor: Int) {
        guard hasFailed else { return }
        hasFailed = false
        until = min(until, floor)
    }

    /// Moves on after a page. The end is an empty page, never a short one:
    /// relays may return fewer than they were asked for.
    mutating func advance(_ answer: RelayAnswer) {
        guard answer.outcome == .answered || (answer.outcome == .unreadable && !answer.events.isEmpty) else {
            hasFailed = true
            return
        }
        hasFailed = false
        hasAnswered = true
        guard let oldest = answer.events.map(\.createdAt).min() else {
            hasEnded = true
            return
        }
        let count = seen.count
        seen.formUnion(answer.events.map(\.id))
        // Ask for the oldest second again, since the page may have cut it in
        // two. Once that brings nothing new, step past it.
        until = seen.count > count ? oldest : oldest - 1
    }
}
