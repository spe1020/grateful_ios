import Foundation
import NostrCore

/// What cards show around a post. Best effort: a count may be low when a
/// relay doesn't answer, so nothing here decides whether a post may show.
public struct PostDetails: Equatable, Sendable {
    /// By author.
    public var profiles: [String: PublicProfile] = [:]
    /// By post ID.
    public var reactions: [String: ReactionCounts] = [:]
    public var replyCounts: [String: Int] = [:]
}

public struct LoadedThread: Equatable, Sendable {
    /// The post itself. Newer than the one that was tapped if the author has
    /// edited that day since.
    public var post: PublicPost
    public var thread: ReplyThread
    public var profiles: [String: PublicProfile]
    /// Too few relays answered, or there are more replies than were read.
    public var mayBeMissingReplies: Bool
}

extension CommunityReader {
    private static let postsPerRequest = 40
    private static let repliesPerRequest = 500

    /// Profiles, reactions and reply counts for a screenful of posts, in one
    /// request per relay (per 40 posts), then one more for deletions.
    public func details(for posts: [PublicPost]) async -> PostDetails {
        let batches = stride(from: 0, to: posts.count, by: Self.postsPerRequest).map { start in
            let part = posts[start..<min(start + Self.postsPerRequest, posts.count)]
            return Self.profileFilter(part.map(\.author)) + Self.aroundFilters(Array(part))
        }
        let found = await gather(batches).events
        let deletions = await deletions(of: found.filter { $0.kind != 0 })
        let time = now()
        var details = PostDetails()
        for author in Set(posts.map(\.author)) { details.profiles[author] = PublicProfile(pubkey: author, from: found) }
        for post in posts {
            details.reactions[post.id] = ReactionCounts(for: post, from: found, deletions: deletions)
            details.replyCounts[post.id] = ReplyThread(under: post, from: found, deletions: deletions, now: time).replies.count
        }
        return details
    }

    /// The replies under a post. Nil when the post itself may no longer show:
    /// it's checked again first, like an entry in the feed.
    public func thread(under tapped: PublicPost) async -> LoadedThread? {
        guard let post = await stillPublic(tapped) else { return nil }
        let filters = Self.replyFilters([post], limit: Self.repliesPerRequest)
        let (found, answered, isFull) = await gather([filters])
        let deletions = await deletions(of: found)
        // An event is signed once and can't turn private, so only the entry
        // above needed the full check; replies can only have been deleted.
        let thread = ReplyThread(under: post, from: found, deletions: deletions, now: now())
        let authors = [post.author] + thread.replies.map(\.post.author)
        let people = await gather(Self.inParts(Array(Set(authors)).sorted()).map(Self.profileFilter)).events
        let profiles = Dictionary(uniqueKeysWithValues: Set(authors).map { ($0, PublicProfile(pubkey: $0, from: people)) })
        return LoadedThread(post: post, thread: thread, profiles: profiles,
                            mayBeMissingReplies: !quorum.isMet(by: answered) || isFull || thread.isCut)
    }

    /// The post a quote points at, or nil for "Post unavailable". Quotes of
    /// journal entries go through the newest-version check, so quoting an old
    /// public version can't bring it back. Server addresses inside the
    /// reference were dropped when it was read.
    public func quoted(_ reference: NostrReference) async -> PublicPost? {
        var found: VerifiedEvent?
        var deletions = Deletions()
        if case .event(let id) = reference {
            found = await gather([[RelayFilter(kinds: [1, EntryAddress.kind], ids: [id], limit: 1)]]).events.first
            if let found { deletions = await self.deletions(of: [found]) }
        }
        switch QuoteRules.resolve(reference, found: found, deletions: deletions, now: now()) {
        case .show(let post): return post
        case .unavailable: return nil
        case .lookUp(let address):
            guard case .show(let post) = await checker.check([address], now: now())[address] else { return nil }
            return post
        }
    }

    /// One person's posts: the ones that would qualify for Community, and
    /// nothing else from their history. It shares this reader's connections
    /// and everything it knows about private and deleted days.
    public nonisolated func reader(for author: String) -> CommunityReader {
        CommunityReader(sharing: self, author: author)
    }

    /// The version of `post` that may show now, if any.
    private func stillPublic(_ post: PublicPost) async -> PublicPost? {
        if let address = post.entryAddress {
            switch await checker.check([address], now: now())[address] {
            case .show(let newest): return newest
            // Nobody to ask: it stays if nothing seen since replaces it.
            case .heldBack(.tooFewRelaysAnswered): return await checker.isStillCurrent(post) ? post : nil
            default: return nil
            }
        }
        _ = await deletions(of: [post.verified])
        return await checker.isStillCurrent(post) ? post : nil
    }

    private func deletions(of events: [VerifiedEvent]) async -> Deletions {
        if !events.isEmpty { _ = await checker.check([], notes: events, now: now()) }
        return await checker.deletions
    }

    /// Asks every relay for all of `batches`. `answered` holds the relays
    /// that answered each of them in full.
    private func gather(_ batches: [[RelayFilter]]) async -> (events: [VerifiedEvent], answered: Set<String>, isFull: Bool) {
        let deadline = ContinuousClock.now + timeout
        let answers = await withTaskGroup(of: (String, RelayAnswer).self) { group in
            for (relay, link) in links {
                for filters in batches { group.addTask { (relay, await link.ask(filters, deadline: deadline)) } }
            }
            var answers: [(String, RelayAnswer)] = []
            for await answer in group { answers.append(answer) }
            return answers
        }
        var events: [String: VerifiedEvent] = [:]
        var failed: Set<String> = []
        for (relay, answer) in answers {
            for e in answer.events { events[e.id] = e }
            if answer.outcome != .answered { failed.insert(relay) }
        }
        await checker.remember(events.values)
        return (Array(events.values), Set(links.keys).subtracting(failed), answers.contains { $0.1.isFull })
    }

    private static func inParts(_ authors: [String]) -> [[String]] {
        stride(from: 0, to: authors.count, by: 100).map { Array(authors[$0..<min($0 + 100, authors.count)]) }
    }

    private static func profileFilter(_ authors: [String]) -> [RelayFilter] {
        let people = Set(authors).sorted()
        return [RelayFilter(kinds: [0], authors: people, limit: people.count * 2 + 8)]
    }

    private static func aroundFilters(_ posts: [PublicPost]) -> [RelayFilter] {
        let entries = posts.compactMap { $0.entryAddress?.coordinate }
        let notes = posts.filter { $0.entryAddress == nil }.map(\.id)
        var filters = replyFilters(posts, limit: 500)
        if !entries.isEmpty { filters.append(RelayFilter(kinds: [7], tags: ["a": entries], limit: 500)) }
        if !notes.isEmpty { filters.append(RelayFilter(kinds: [7], tags: ["e": notes], limit: 500)) }
        return filters
    }

    /// Comments on entries by address, so those on earlier versions count;
    /// replies to notes by ID.
    private static func replyFilters(_ posts: [PublicPost], limit: Int) -> [RelayFilter] {
        let entries = posts.compactMap { $0.entryAddress?.coordinate }
        let notes = posts.filter { $0.source == .note }.map(\.id)
        var filters: [RelayFilter] = []
        if !entries.isEmpty { filters.append(RelayFilter(kinds: [1111], tags: ["A": entries], limit: limit)) }
        if !notes.isEmpty { filters.append(RelayFilter(kinds: [1], tags: ["e": notes], limit: limit)) }
        return filters
    }
}
