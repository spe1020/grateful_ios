import XCTest
import NostrCore
@testable import CommunityCore

final class ThreadAndCountTests: XCTestCase {
    func note(_ who: Person) throws -> PublicPost {
        try XCTUnwrap(NoteRules.readable(who.sign(1, at: 100, [], "A note."), deletions: Deletions(), now: testNow, limits: DisplayLimits()))
    }

    func entry(_ who: Person) throws -> PublicPost { try XCTUnwrap(decide(who.address, [who.entry(at: 100)]).shown) }

    func thread(_ post: PublicPost, _ events: [VerifiedEvent], deletions: [VerifiedEvent] = [], limits: DisplayLimits = DisplayLimits()) -> ReplyThread {
        ReplyThread(under: post, from: events, deletions: Deletions(deletions), now: testNow, limits: limits)
    }

    func testCommentsOnAnEntry() throws {
        let ana = try Person(), ben = try Person(), eve = try Person()
        let post = try entry(ana), at = ana.address.coordinate
        let top = try ben.sign(1111, at: 200, [["A", at], ["K", "36669"], ["P", ana.pubkey], ["a", at], ["e", post.id], ["k", "36669"]])
        let nested = try ana.sign(1111, at: 300, [["A", at], ["e", top.id], ["k", "1111"]])
        let deeper = try ben.sign(1111, at: 250, [["A", at], ["e", nested.id], ["k", "1111"]])
        let other = "36669:\(ana.pubkey):2026-12-12"
        let strays = [
            try eve.sign(1111, at: 200, [["A", other], ["a", other]]),
            try eve.sign(1111, at: 200, [["A", other], ["e", top.id], ["k", "1111"]]),
            try eve.sign(1111, at: 200, [["A", other], ["e", post.id], ["k", "36669"]]),
            try eve.sign(1111, at: 200, [["a", at]]),
            try eve.sign(1111, at: 200, [["A", at]]),
            try eve.sign(1111, at: 200, [["A", at], ["e", "not-an-id"]]),
            try eve.sign(1, at: 200, [["e", post.id, "", "root"], ["a", at], ["A", at]]),
            try eve.sign(1111, at: 200, [["A", at], ["a", at]], "  "),
            try eve.sign(1111, at: testNow + 5_000, [["A", at], ["a", at]]),
        ]
        for order in permutations([top, nested, deeper]) {
            let t = thread(post, strays + order + order)
            XCTAssertEqual(t.replies.map(\.id), [top.id, deeper.id, nested.id], "oldest first, once each")
            XCTAssertEqual(t.replies.map(\.parentID), [nil, nested.id, top.id])
            XCTAssertEqual(t.replies.first?.post.source, .comment)
        }
        XCTAssertEqual(thread(post, [top, nested], deletions: [try ben.sign(5, at: 400, [["e", top.id]])]).replies.map(\.id), [nested.id])
        XCTAssertEqual(thread(post, [top], deletions: [try eve.sign(5, at: 400, [["e", top.id]])]).replies.count, 1)
    }

    func testACommentThatNamesTheEntryOnlyByIDAnswersTheEntry() throws {
        let ana = try Person(), ben = try Person()
        let post = try entry(ana), root = ["A", ana.address.coordinate]
        let earlierVersion = String(repeating: "1", count: 64)
        for tags in [[root, ["e", post.id]], [root, ["e", post.id], ["k", "36669"]], [root, ["e", earlierVersion], ["k", "36669"]]] {
            let replies = thread(post, [try ben.sign(1111, at: 200, tags)]).replies
            XCTAssertEqual(replies.count, 1)
            XCTAssertNil(replies.first?.parentID)
        }
    }

    func testRepliesToANote() throws {
        let ana = try Person(), ben = try Person()
        let post = try note(ana)
        let direct = try ben.sign(1, at: 200, [["e", post.id, "", "root"]])
        let marked = try ana.sign(1, at: 300, [["e", post.id, "", "root"], ["e", direct.id, "", "reply"]])
        let unmarked = try ben.sign(1, at: 400, [["e", post.id], ["e", marked.id]])
        let comment = try ben.sign(1111, at: 500, [["E", post.id], ["e", post.id]])
        let quote = try ben.sign(1, at: 600, [["q", post.id]])
        let t = thread(post, [quote, comment, unmarked, marked, direct, post.verified])
        XCTAssertEqual(t.replies.map(\.id), [direct.id, marked.id, unmarked.id])
        XCTAssertEqual(t.replies.map(\.parentID), [nil, direct.id, marked.id])
        XCTAssertEqual(NoteReferences(t.replies[1].post)?.root, post.id)
        XCTAssertNil(NoteReferences(try ben.sign(1, at: 1, [["e"], ["e", "junk"], ["e", post.id.uppercased()]])))
    }

    func testALongChainIsCutNotRecursed() throws {
        let ana = try Person()
        let post = try note(ana)
        var chain: [VerifiedEvent] = [], last = post.id
        for i in 0..<60 {
            let e = try ana.sign(1, at: 200 + i, [["e", post.id, "", "root"], ["e", last, "", "reply"]])
            chain.append(e)
            last = e.id
        }
        var limits = DisplayLimits()
        limits.maxReplies = 50
        let t = thread(post, chain.reversed(), limits: limits)
        XCTAssertEqual(t.replies.map(\.id), chain.prefix(50).map(\.id))
        XCTAssertTrue(t.isCut)
        XCTAssertFalse(thread(post, chain).isCut)
    }

    func testReactionCounts() throws {
        let ana = try Person(), ben = try Person(), eve = try Person()
        let post = try entry(ana)
        let a = ["a", ana.address.coordinate]
        let thanks = try ben.sign(7, at: 200, [a, ["e", post.id]], "🙏")
        let again = try ben.sign(7, at: 201, [a], "🙏")
        let events = [thanks, again, thanks, try eve.sign(7, at: 200, [a], "🙏"), try ana.sign(7, at: 200, [a], "-"),
                      try eve.sign(7, at: 200, [["a", "36669:\(ana.pubkey):2026-12-12"]], "🌱"), try eve.sign(1, at: 200, [a], "🌱"),
                      try eve.sign(7, at: 200, [a], String(repeating: "🌱", count: 1_000))]
        let counts = ReactionCounts(for: post, from: events, deletions: Deletions())
        XCTAssertEqual(counts.counts, [2, 0, 0, 0, 0])
        XCTAssertEqual(counts.others, 1)
        // Taking one back leaves the other; taking both back removes the person.
        let undoOne = try ben.sign(5, at: 300, [["e", thanks.id], ["k", "7"]])
        let undoBoth = try ben.sign(5, at: 300, [["e", thanks.id], ["e", again.id], ["k", "7"]])
        let byEve = try eve.sign(5, at: 300, [["e", thanks.id], ["e", again.id]])
        XCTAssertEqual(ReactionCounts(for: post, from: events, deletions: Deletions([undoOne])).counts[0], 2)
        XCTAssertEqual(ReactionCounts(for: post, from: events, deletions: Deletions([undoBoth])).counts[0], 1)
        XCTAssertEqual(ReactionCounts(for: post, from: events, deletions: Deletions([byEve])).counts[0], 2)
    }

    // MARK: - Quotes

    func testAQuoteCannotBringBackAnOldPublicEntry() throws {
        let ana = try Person()
        let old = try ana.entry(at: 100)
        let resolve = { (r: NostrReference, found: VerifiedEvent?) in QuoteRules.resolve(r, found: found, deletions: Deletions(), now: testNow) }
        // By event ID, or by address: neither shows it, both ask for a lookup.
        XCTAssertEqual(resolve(.event(id: old.id), old), .lookUp(ana.address))
        XCTAssertEqual(resolve(.address(kind: 36669, pubkey: ana.pubkey, identifier: testDay), old), .lookUp(ana.address))
        XCTAssertEqual(decide(ana.address, [old, try ana.privateEntry(at: 200)]), .hidden)
    }

    func testQuotedNotes() throws {
        let ana = try Person()
        let note = try ana.sign(1, at: 100, [], "Quoted."), other = try ana.sign(1, at: 100, [], "Another.")
        func resolve(_ id: String, _ found: VerifiedEvent?, _ deletions: [VerifiedEvent] = []) -> QuoteRules.Outcome {
            QuoteRules.resolve(.event(id: id), found: found, deletions: Deletions(deletions), now: testNow)
        }
        guard case .show(let post) = resolve(note.id, note) else { return XCTFail() }
        XCTAssertEqual(post.content, "Quoted.")
        XCTAssertEqual(resolve(note.id, nil), .unavailable)
        XCTAssertEqual(resolve(note.id, other), .unavailable, "not what was asked for")
        XCTAssertEqual(resolve(note.id, note, [try ana.sign(5, at: 200, [["e", note.id]])]), .unavailable)
        for kind in [0, 4, 7, 1111, 30023, 30078] {
            let e = try ana.sign(kind, at: 100, [["d", "x"]])
            XCTAssertEqual(resolve(e.id, e), .unavailable, "\(kind)")
        }
        XCTAssertEqual(QuoteRules.resolve(.address(kind: 30078, pubkey: ana.pubkey, identifier: "x"), found: nil, deletions: Deletions(), now: testNow), .unavailable)
    }
}
