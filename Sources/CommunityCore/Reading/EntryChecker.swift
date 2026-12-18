import Foundation
import NostrCore

/// Asks every relay about posts before they show: is there a newer version of
/// this entry, perhaps a private one, and has the author deleted it?
///
/// It remembers the newest version and the deletions it has seen until the
/// app quits, so an older copy can't come back because fewer relays answered.
actor EntryChecker {
    private let links: [String: RelayLink]
    private let quorum: LookupQuorum
    private let timeout: Duration
    private var newest: [EntryAddress: VerifiedEvent] = [:]
    private var deletionEvents: [String: VerifiedEvent] = [:]
    private var ownPrivateDays: Set<EntryAddress> = []

    init(links: [String: RelayLink], quorum: LookupQuorum, timeout: Duration) {
        self.links = links
        self.quorum = quorum
        self.timeout = timeout
    }

    /// Days this iPhone knows are private or deleted, even if no relay does
    /// yet. They never show, whatever relays say.
    func setOwnPrivateDays(_ days: Set<EntryAddress>) {
        ownPrivateDays = days
    }

    /// Every entry version and deletion received anywhere goes through here.
    /// The only test is the signature: size, date and format come later.
    func remember(_ events: some Sequence<VerifiedEvent>) {
        for e in events {
            if e.kind == 5 {
                deletionEvents[e.id] = e
            } else if let address = EntryAddress(of: e) {
                let versions = [newest[address], e].compactMap { $0 }
                newest[address] = EntryGate.newestVersion(of: address, in: versions)
            }
        }
    }

    var deletions: Deletions { Deletions(deletionEvents.values) }

    /// Whether `post` may stay on screen when the relays can't be asked: it
    /// passed the check before, and nothing seen since replaces it.
    func isStillCurrent(_ post: PublicPost) -> Bool {
        if deletions.removes(post.verified) { return false }
        guard let address = post.entryAddress else { return true }
        return !ownPrivateDays.contains(address) && newest[address]?.id == post.id
    }

    /// One decision per entry. `notes` are checked for deletions only, as far
    /// as the relays answer; read them from `deletions` afterwards.
    func check(_ entries: [EntryAddress], notes: [VerifiedEvent] = [], now: Int) async -> [EntryAddress: EntryGate.Decision] {
        let asked = Set(entries).subtracting(ownPrivateDays)
        let deadline = ContinuousClock.now + timeout
        let before = newest
        var answered = await ask(
            asked.map { LookupItem(author: $0.author, day: $0.day, id: before[$0]?.id) }
                + notes.map { LookupItem(author: $0.author, day: nil, id: $0.id) },
            deadline: deadline)

        // A version nobody had asked about yet may have been deleted by ID.
        let found = asked.filter { address in
            guard let e = newest[address] else { return false }
            return e.id != before[address]?.id && !EntryGate.isMarkedPrivate(e)
        }
        if !found.isEmpty {
            let items = found.map { LookupItem(author: $0.author, day: nil, id: newest[$0]?.id) }
            let second = await ask(items, deadline: deadline)
            for (address, item) in zip(found, items) {
                let first = LookupItem(author: address.author, day: address.day, id: before[address]?.id)
                answered[first] = answered[first, default: []].intersection(second[item] ?? [])
            }
        }

        let deletions = deletions
        var decisions: [EntryAddress: EntryGate.Decision] = [:]
        for address in entries {
            guard asked.contains(address), !ownPrivateDays.contains(address) else {
                decisions[address] = .hidden
                continue
            }
            let item = LookupItem(author: address.author, day: address.day, id: before[address]?.id)
            decisions[address] = EntryGate.decide(
                EntryLookup(address: address, versions: newest[address].map { [$0] } ?? [], deletions: deletions,
                            answered: answered[item] ?? []),
                now: now, quorum: quorum)
        }
        return decisions
    }

    /// The relays that fully answered, for each item. Waits for all of them,
    /// up to the deadline: the slow one may hold the private version.
    private func ask(_ items: [LookupItem], deadline: ContinuousClock.Instant) async -> [LookupItem: Set<String>] {
        let batches = LookupItem.batches(items)
        return await withTaskGroup(of: (String, [LookupItem], Bool, [VerifiedEvent]).self) { group in
            for (relay, link) in links {
                for batch in batches {
                    group.addTask {
                        let (events, isComplete) = await Self.ask(link, batch, deadline: deadline)
                        return (relay, batch, isComplete, events)
                    }
                }
            }
            var answered: [LookupItem: Set<String>] = [:]
            for await (relay, batch, isComplete, events) in group {
                remember(events)
                if isComplete { for item in batch { answered[item, default: []].insert(relay) } }
            }
            return answered
        }
    }

    /// Asks one relay. An answer that may have been cut short is asked again
    /// in halves; one that's still too long for a single item doesn't count.
    private static func ask(_ link: RelayLink, _ items: [LookupItem],
                            deadline: ContinuousClock.Instant) async -> (events: [VerifiedEvent], isComplete: Bool) {
        let answer = await link.ask(LookupItem.filters(items), deadline: deadline)
        guard answer.outcome == .answered else { return (answer.events, false) }
        guard answer.isFull else { return (answer.events, true) }
        guard items.count > 1 else { return (answer.events, false) }
        let half = items.count / 2
        async let first = ask(link, Array(items[..<half]), deadline: deadline)
        async let second = ask(link, Array(items[half...]), deadline: deadline)
        let (a, b) = await (first, second)
        return (answer.events + a.events + b.events, a.isComplete && b.isComplete)
    }
}

/// One post to look up: an entry by author and day, with the ID of the
/// version already known, or a note by ID.
struct LookupItem: Hashable, Sendable {
    let author: String
    let day: String?
    let id: String?

    /// Relays limit how many filters a request has and how long it is. Only
    /// entries need a filter per author; notes share one.
    private static let maxEntries = 40, maxAuthors = 8, maxNotes = 100

    static func batches(_ items: [LookupItem]) -> [[LookupItem]] {
        let sorted = Set(items).sorted { ($0.author, $0.day ?? "", $0.id ?? "") < ($1.author, $1.day ?? "", $1.id ?? "") }
        var batches: [[LookupItem]] = []
        var authors: Set<String> = []
        for item in sorted where item.day != nil {
            if batches.isEmpty || batches[batches.count - 1].count == maxEntries
                || (!authors.contains(item.author) && authors.count == maxAuthors) {
                batches.append([])
                authors = []
            }
            authors.insert(item.author)
            batches[batches.count - 1].append(item)
        }
        let notes = sorted.filter { $0.day == nil }
        return batches + stride(from: 0, to: notes.count, by: maxNotes).map { Array(notes[$0..<min($0 + maxNotes, notes.count)]) }
    }

    /// No date limits: the version that matters may be from any time. Entries
    /// have a filter per author, because authors and days together in one
    /// would also match every other pairing.
    static func filters(_ items: [LookupItem]) -> [RelayFilter] {
        var filters: [RelayFilter] = []
        let entries = items.compactMap { item in item.day.map { EntryAddress(author: item.author, day: $0) } }
        for (author, own) in Dictionary(grouping: entries, by: \.author).sorted(by: { $0.key < $1.key }) {
            filters.append(RelayFilter(kinds: [EntryAddress.kind], authors: [author], tags: ["d": own.map(\.day)],
                                       limit: own.count * 2 + 8))
        }
        let authors = Set(items.map(\.author)).sorted()
        if !entries.isEmpty {
            filters.append(RelayFilter(kinds: [5], authors: authors, tags: ["a": entries.map(\.coordinate)],
                                       limit: entries.count * 4 + 40))
        }
        let ids = items.compactMap(\.id)
        if !ids.isEmpty {
            filters.append(RelayFilter(kinds: [5], authors: authors, tags: ["e": ids], limit: ids.count * 2 + 40))
        }
        return filters
    }
}
