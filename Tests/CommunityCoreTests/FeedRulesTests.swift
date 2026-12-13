import XCTest
import NostrCore
@testable import CommunityCore

final class FeedRulesTests: XCTestCase {
    /// The set Community may move to. Seth hasn't decided, so it lives here
    /// and not in the module.
    let proposedTags: Set<String> = ["gratefulday", "grateful", "gratefulchain", "thankful", "blessed"]

    func post(_ e: VerifiedEvent, _ tags: Set<String>, deletions: [VerifiedEvent] = []) -> PublicPost? {
        NoteRules(tags: tags).post(e, deletions: Deletions(deletions), now: testNow)
    }

    func testTheTagListIsAnInput() throws {
        let ana = try Person()
        let website = NoteRules.websiteTags
        let expected: [(String, website: Bool, proposed: Bool)] = [
            ("grateful", true, true), ("gratefulchain", true, true), ("thankful", true, true), ("blessed", true, true),
            ("faithstr", true, false), ("biblestr", true, false), ("gratefulday", false, true), ("gratefuldayspace", false, false),
            ("Grateful", false, false), ("grateful ", false, false), ("#grateful", false, false), ("", false, false), ("nostr", false, false),
        ]
        for (tag, inWebsite, inProposed) in expected {
            let note = try ana.sign(1, at: 100, [["t", tag]])
            XCTAssertEqual(post(note, website) != nil, inWebsite, tag)
            XCTAssertEqual(post(note, proposedTags) != nil, inProposed, tag)
            // Replies follow the same list.
            let reply = try ana.sign(1, at: 100, [["e", note.id], ["t", tag]])
            XCTAssertEqual(post(reply, proposedTags) != nil, inProposed, tag)
        }
        // A faith post that also carries a gratitude tag stays.
        XCTAssertNotNil(post(try ana.sign(1, at: 100, [["t", "biblestr"], ["t", "blessed"]]), proposedTags))
        XCTAssertNil(post(try ana.sign(1, at: 100, [["t", "grateful"]]), []))
    }

    func testNotesThatStayOut() throws {
        let ana = try Person(), eve = try Person()
        let tag = [["t", "grateful"]]
        let note = try ana.sign(1, at: 100, tag)
        XCTAssertNotNil(post(note, proposedTags))
        XCTAssertNil(post(note, proposedTags, deletions: [try ana.sign(5, at: 200, [["e", note.id]])]), "deleted")
        XCTAssertNotNil(post(note, proposedTags, deletions: [try eve.sign(5, at: 200, [["e", note.id]])]), "not Eve's to delete")
        XCTAssertNil(post(try ana.sign(1, at: testNow + 901, tag), proposedTags), "dated ahead")
        XCTAssertNil(post(try ana.sign(1, at: 100, tag, String(repeating: "a", count: 70_000)), proposedTags), "too large")
        XCTAssertNil(post(try ana.sign(1, at: 100, tag, "\u{200B}\u{2060}\u{3164}\n\u{2800}"), proposedTags), "invisible")
        XCTAssertNil(post(try ana.sign(1, at: 100, [["t"], [], ["grateful"], ["T", "grateful"]]), proposedTags), "broken tags")
        // Other kinds never come in as notes, a journal entry least of all.
        for kind in [0, 5, 6, 7, 1111, 30023, 36669] { XCTAssertNil(post(try ana.sign(kind, at: 100, tag + [["d", testDay]]), proposedTags)) }
    }

    func entryPost(_ who: Person, at: Int, day: String, number: Int, midnight: Int) throws -> PublicPost {
        let e = try who.sign(36669, at: at, [["d", day], ["published_at", "\(midnight)"], ["day", "\(number)"]])
        return try XCTUnwrap(decide(EntryAddress(author: who.pubkey, day: day), [e]).shown)
    }

    func testOneCardPerPersonPerDay() throws {
        let ana = try Person(), ben = try Person()
        let midnight = 1_796_968_800
        let entry = try entryPost(ana, at: midnight + 5_000, day: testDay, number: 345, midnight: midnight)
        func shared(_ who: Person, day: String, at: Int) throws -> PublicPost {
            try XCTUnwrap(post(who.sign(1, at: at, [["t", "gratefulday"], ["t", "gratefuldayspace"], ["day", day]]), proposedTags))
        }
        let same = try shared(ana, day: "345", at: midnight + 9_000)
        XCTAssertEqual(Feed.merge([same, entry]).map(\.id), [entry.id])
        XCTAssertEqual(Feed.merge([same]).map(\.id), [same.id], "with no public entry showing, the shared note stays")
        for other in [try shared(ana, day: "344", at: midnight), try shared(ben, day: "345", at: midnight), try shared(ana, day: "345", at: midnight - 365 * 86_400),
                      try XCTUnwrap(post(ana.sign(1, at: midnight, [["t", "grateful"], ["day", "345"]]), proposedTags))] {
            XCTAssertEqual(Feed.merge([entry, other]).count, 2)
        }
    }

    func testOnlyTheNewestOfTwoVersionsOfADayStays() throws {
        let ana = try Person(), ben = try Person()
        let old = try entryPost(ana, at: 100, day: testDay, number: 345, midnight: 50)
        let new = try entryPost(ana, at: 200, day: testDay, number: 345, midnight: 50)
        let nextDay = try entryPost(ana, at: 90, day: "2026-12-12", number: 346, midnight: 50)
        let bens = try entryPost(ben, at: 80, day: testDay, number: 345, midnight: 50)
        for order in permutations([old, new, nextDay, bens]) {
            XCTAssertEqual(Feed.merge(order).map(\.id), [new.id, nextDay.id, bens.id])
        }
    }

    /// Numbers from strangers must never crash the app.
    func testExtremeNumbersAreSafe() throws {
        let ana = try Person()
        let entry = try entryPost(ana, at: Int.min, day: testDay, number: 345, midnight: Int.max)
        let note = try XCTUnwrap(post(ana.sign(1, at: Int.min, [["t", "gratefulday"], ["day", "345"]]), proposedTags))
        XCTAssertEqual(Feed.merge([entry, note]).count, 2)
        XCTAssertNil(post(try ana.sign(1, at: Int.max, [["t", "gratefulday"]]), proposedTags))
        XCTAssertEqual(decide(ana.address, [try ana.entry(at: Int.min)], deletions: [try ana.deleteDay(at: Int.min)]), .hidden)
    }

    func testOrderDoesNotDependOnArrival() throws {
        let ana = try Person()
        let posts = try [300, 200, 200, 100].enumerated().map { i, at in
            try XCTUnwrap(post(ana.sign(1, at: at, [["t", "grateful"]], "note \(i)"), proposedTags))
        }
        let expected = [posts[0].id] + [posts[1].id, posts[2].id].sorted() + [posts[3].id]
        for order in permutations(posts) { XCTAssertEqual(Feed.merge(order + order).map(\.id), expected) }
    }
}
