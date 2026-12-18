import Foundation
import NostrCore

/// What the feed shows after a load.
public struct CommunityFeed: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case loaded
        /// Enough relays answered, and there is nothing to show.
        case quiet
        /// Too few relays answered. `posts` is what was on screen before.
        case failed
    }

    public var state: State
    public var posts: [PublicPost]
    /// Some relays didn't answer, so something may be missing. Never set
    /// because of a private or deleted entry: that must not be hinted at.
    public var mayBeMissingPosts: Bool
    public var hasEarlier: Bool
}

/// Reads the Community feed. It connects on the first load, never before, and
/// uses one fixed set of relays for everyone, so that no relay learns which
/// account is reading. Posts are kept in memory only.
public actor CommunityReader {
    /// `LookupQuorum.community` says which of these must answer before a
    /// journal entry shows. nostr.wine doesn't count, but what it returns does.
    public static let relays = ["wss://relay.damus.io", "wss://nos.lol", "wss://relay.primal.net", "wss://nostr.wine"]

    static let postsPerLoad = 15
    private static let maxRounds = 6
    private static let postsPerCheck = 40

    /// One pass down the feed, from a refresh until the next one.
    private struct Session {
        var positions: [FeedPosition]
        /// Received, but not yet decided on.
        var waiting: [String: VerifiedEvent] = [:]
        var decided: Set<String> = []
        var decidedEntries: Set<EntryAddress> = []
        /// How far down the feed has been shown.
        var floor = Int.max
        var posts: [PublicPost] = []
        var hasHeldBack = false
    }

    let links: [String: RelayLink]
    let checker: EntryChecker
    let quorum: LookupQuorum
    let timeout: Duration
    let now: @Sendable () -> Int
    private let rules: NoteRules
    /// Nil for the feed; a person's key for their profile.
    private let author: String?
    private var session: Session?
    /// The newest load wins; the result of an older one is thrown away.
    private var load = 0

    /// `now` is the time in Unix seconds.
    public init(tags: Set<String>, now: @escaping @Sendable () -> Int) {
        self.init(tags: tags, now: now, relays: Self.relays, quorum: .community, connector: SystemConnector(), timeout: .seconds(3))
    }

    init(tags: Set<String>, now: @escaping @Sendable () -> Int, relays: [String], quorum: LookupQuorum,
         connector: any RelayConnector, timeout: Duration) {
        var links: [String: RelayLink] = [:]
        for relay in relays {
            if let url = URL(string: relay) { links[relay] = RelayLink(url: url, connector: connector) }
        }
        self.links = links
        self.checker = EntryChecker(links: links, quorum: quorum, timeout: timeout)
        self.rules = NoteRules(tags: tags)
        self.quorum = quorum
        self.timeout = timeout
        self.now = now
        self.author = nil
    }

    init(sharing other: CommunityReader, author: String) {
        links = other.links
        checker = other.checker
        quorum = other.quorum
        timeout = other.timeout
        now = other.now
        rules = other.rules
        self.author = author
    }

    /// The person's own days that are private or deleted on this iPhone.
    /// Dates only; nothing else about the journal reaches this module.
    public func setOwnPrivateDays(_ days: Set<String>, author: String) async {
        await checker.setOwnPrivateDays(Set(days.map { EntryAddress(author: author, day: $0) }))
    }

    /// Closes every connection: in the background, and when Community is
    /// turned off. The next load opens them again.
    public func close() async {
        load += 1
        for link in links.values { await link.close() }
    }

    /// Loads the top of the feed again, checking every entry afresh. Nil when
    /// cancelled, or when a newer load has started.
    public func refresh() async -> CommunityFeed? {
        // Opening a person's posts isn't asking to try again, so it doesn't
        // wait for a relay that just went silent in the feed.
        if author == nil || session != nil {
            for link in links.values { await link.wake() }
        }
        // Dated ahead by more than the limit can't show, so start there:
        // a page of far-future posts would otherwise hide the real ones.
        let start = now() + rules.limits.maxSecondsAhead
        let positions = links.keys.sorted().flatMap { relay in
            FeedPosition.Source.allCases.map { FeedPosition(relay: relay, source: $0, until: start) }
        }
        return await run(Session(positions: positions), isRefresh: true)
    }

    /// Loads about 15 more posts below the ones shown.
    public func loadEarlier() async -> CommunityFeed? {
        guard let session else { return await refresh() }
        return await run(session, isRefresh: false)
    }

    private func run(_ start: Session, isRefresh: Bool) async -> CommunityFeed? {
        load += 1
        let load = load
        var next = start
        // A relay that failed gets another try with each load.
        for i in next.positions.indices { next.positions[i].retry(from: next.floor) }
        await fill(&next)
        guard load == self.load, !Task.isCancelled else { return nil }

        // A day that turned private since it was shown goes at once.
        next.posts = await stillCurrent(next.posts)
        let feed = result(of: next)
        let old = session?.posts ?? []
        guard load == self.load else { return nil }
        // Likewise, one relay's few posts don't replace a full screen.
        if feed.state == .failed || (isRefresh && !hasAnsweredEnough(next) && !old.isEmpty) {
            // What's on screen stays, except what is now known to be private
            // or deleted. The position stays too, so a retry picks up there.
            let kept = await stillCurrent(old)
            guard load == self.load else { return nil }
            session?.posts = kept
            return CommunityFeed(state: .failed, posts: kept, mayBeMissingPosts: true,
                                 hasEarlier: session.map(hasEarlier) ?? false)
        }
        session = next
        return feed
    }

    private func fill(_ session: inout Session) async {
        let top = session.floor, target = session.posts.count + Self.postsPerLoad
        for round in 0..<Self.maxRounds {
            // What's left from the last load comes first.
            if round > 0 || session.waiting.isEmpty || frontier(of: session) == nil {
                guard await fetch(&session) || !session.waiting.isEmpty else { return }
            }
            while session.posts.count < target, await decideNext(&session, top: top) {}
            if session.posts.count >= target || Task.isCancelled { return }
        }
    }

    /// The point every relay still being read has reached; nothing older may
    /// show yet. Nil before the first page.
    private func frontier(of session: Session) -> Int? {
        if session.positions.contains(where: { $0.isActive && !$0.hasAnswered }) { return nil }
        return session.positions.filter(\.isActive).map(\.until).max() ?? .min
    }

    /// Reads one more page of whichever kind of post is holding the feed
    /// back. False when there is nothing left to read.
    private func fetch(_ session: inout Session) async -> Bool {
        let active = session.positions.indices.filter { session.positions[$0].isActive }
        guard let furthest = active.max(by: { session.positions[$0].until < session.positions[$1].until }) else { return false }
        let unread = active.filter { !session.positions[$0].hasAnswered }
        let source = session.positions[furthest].source
        let chosen = unread.isEmpty ? active.filter { session.positions[$0].source == source } : unread

        let deadline = ContinuousClock.now + timeout
        let answers = await withTaskGroup(of: (Int, RelayAnswer).self) { group in
            for i in chosen {
                let position = session.positions[i]
                guard let link = links[position.relay] else { continue }
                let filter = position.filter(tags: rules.tags, author: author)
                group.addTask { (i, await link.ask([filter], deadline: deadline)) }
            }
            var answers: [(Int, RelayAnswer)] = []
            for await answer in group { answers.append(answer) }
            return answers
        }
        for (i, answer) in answers {
            session.positions[i].advance(answer)
            await checker.remember(answer.events)
            for e in answer.events where !session.decided.contains(e.id) { session.waiting[e.id] = e }
        }
        return true
    }

    /// Decides on the next posts down, newest first. False when none can be
    /// decided before more has been read.
    private func decideNext(_ session: inout Session, top: Int) async -> Bool {
        guard let frontier = frontier(of: session) else { return false }
        let ready = session.waiting.values.filter { $0.createdAt > frontier || frontier == .min }
            .sorted { ($1.createdAt, $0.id) < ($0.createdAt, $1.id) }
        guard !ready.isEmpty else { return false }

        let time = now()
        var entries: [EntryAddress] = [], notes: [VerifiedEvent] = []
        for e in ready {
            if entries.count + notes.count == Self.postsPerCheck { break }
            session.waiting[e.id] = nil
            session.decided.insert(e.id)
            session.floor = min(session.floor, e.createdAt)
            if let address = EntryAddress(of: e) {
                if session.decidedEntries.insert(address).inserted { entries.append(address) }
            } else if rules.post(e, deletions: Deletions(), now: time) != nil {
                notes.append(e)
            }
        }

        let decisions = await checker.check(entries, notes: notes, now: time)
        let deletions = await checker.deletions
        var found = notes.compactMap { rules.post($0, deletions: deletions, now: time) }
        for (address, decision) in decisions {
            switch decision {
            case .show(let post):
                // The lookup may have found a newer version than the page did.
                if post.createdAt <= top { found.append(post) }
            case .heldBack(.tooFewRelaysAnswered):
                session.hasHeldBack = true
                // It was on screen and passed the check then.
                if let shown = self.session?.posts.first(where: { $0.entryAddress == address }), await checker.isStillCurrent(shown) {
                    found.append(shown)
                }
            case .hidden, .heldBack:
                break
            }
        }
        session.posts = Feed.merge(session.posts + found)
        return true
    }

    private func stillCurrent(_ posts: [PublicPost]) async -> [PublicPost] {
        var kept: [PublicPost] = []
        for post in posts where await checker.isStillCurrent(post) { kept.append(post) }
        return kept
    }

    private func hasEarlier(_ session: Session) -> Bool {
        !session.waiting.isEmpty || session.positions.contains { !$0.hasEnded }
    }

    /// For both kinds of post, as many relays as a journal entry needs.
    private func hasAnsweredEnough(_ session: Session) -> Bool {
        FeedPosition.Source.allCases.allSatisfy { source in
            quorum.isMet(by: Set(session.positions.filter { $0.source == source && $0.hasAnswered && !$0.hasFailed }.map(\.relay)))
        }
    }

    private func result(of session: Session) -> CommunityFeed {
        let answeredEnough = hasAnsweredEnough(session)
        let hasEarlier = hasEarlier(session)
        let state: CommunityFeed.State
        if !session.posts.isEmpty {
            state = .loaded
        } else if !answeredEnough || session.hasHeldBack {
            state = .failed
        } else {
            state = session.positions.contains(where: \.isActive) || !session.waiting.isEmpty ? .loaded : .quiet
        }
        return CommunityFeed(state: state, posts: session.posts, mayBeMissingPosts: !answeredEnough || session.hasHeldBack,
                             hasEarlier: hasEarlier)
    }
}
