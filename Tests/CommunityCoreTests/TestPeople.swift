import XCTest
import NostrCore
@testable import CommunityCore

/// A made-up author. Signing lives in the tests only: CommunityCore can't.
struct Person {
    let key: Data
    let pubkey: String

    init() throws {
        key = try NostrKeys.generatePrivateKey()
        pubkey = NostrKeys.hex(try NostrKeys.publicKey(for: key))
    }

    func raw(_ kind: Int, at: Int, _ tags: [[String]] = [], _ content: String = "x") throws -> NostrEvent {
        try UnsignedEvent(kind: kind, tags: tags, content: content).signed(privateKey: key, createdAt: at)
    }

    func sign(_ kind: Int, at: Int, _ tags: [[String]] = [], _ content: String = "x") throws -> VerifiedEvent {
        try XCTUnwrap(VerifiedEvent(raw(kind, at: at, tags, content)))
    }

    /// A well-formed public entry for `day` unless `tags` adds to it.
    func entry(at: Int, day: String = testDay, _ extra: [[String]] = [], _ content: String = "Old public words.") throws -> VerifiedEvent {
        try sign(36669, at: at, [["d", day], ["published_at", "1796968800"], ["day", "345"]] + extra, content)
    }

    func privateEntry(at: Int, words: String = "Private words.") throws -> VerifiedEvent {
        try entry(at: at, [["encrypted", "nip44"]], NIP44.encryptToSelf(words, privateKey: key))
    }

    func deleteDay(at: Int, day: String = testDay) throws -> VerifiedEvent {
        try sign(5, at: at, [["a", "36669:\(pubkey):\(day)"], ["k", "36669"]])
    }

    var address: EntryAddress { EntryAddress(author: pubkey, day: testDay) }
}

let testDay = "2026-12-11"
let testNow = 1_797_100_000
let damus = "wss://relay.damus.io", nos = "wss://nos.lol", primal = "wss://relay.primal.net", wine = "wss://nostr.wine"

extension EntryGate.Decision {
    var shown: PublicPost? { if case .show(let post) = self { post } else { nil } }
}

func decide(_ address: EntryAddress, _ versions: [VerifiedEvent], deletions: [VerifiedEvent] = [],
            answered: Set<String> = [damus, nos, primal]) -> EntryGate.Decision {
    EntryGate.decide(EntryLookup(address: address, versions: versions, deletions: Deletions(deletions), answered: answered), now: testNow)
}

func permutations<T>(_ items: [T]) -> [[T]] {
    guard items.count > 1 else { return [items] }
    return items.indices.flatMap { i -> [[T]] in
        var rest = items
        let item = rest.remove(at: i)
        return permutations(rest).map { [item] + $0 }
    }
}
