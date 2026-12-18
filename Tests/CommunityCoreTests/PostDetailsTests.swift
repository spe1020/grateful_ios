import XCTest
import NostrCore
@testable import CommunityCore

private let all = [damus, nos, primal, wine]

private func community(_ events: [NostrEvent]) -> (CommunityReader, FakeRelays) {
    let relays = FakeRelays(Dictionary(uniqueKeysWithValues: all.map { ($0, .init(events: events)) }))
    return (CommunityReader(tags: ["grateful"], now: { testNow }, relays: all, quorum: .community,
                            connector: relays, timeout: .seconds(10)), relays)
}

private func note(_ person: Person, at: Int, _ words: String = "Thankful.") throws -> NostrEvent {
    try person.raw(1, at: at, [["t", "grateful"]], words)
}

private func send(_ event: NostrEvent, to relays: FakeRelays, only: [String] = all) {
    for name in only { relays.change(name) { $0.events.append(event) } }
}

final class PostDetailsTests: XCTestCase {
    func testDetailsForAScreenfulInOneRequestPerRelay() async throws {
        let ann = try Person(), bob = try Person(), cat = try Person()
        let entry = try ann.entry(at: 200).event, post = try note(bob, at: 100)
        let address = "36669:\(ann.pubkey):\(testDay)"
        let gone = try cat.raw(7, at: 211, [["e", post.id]], "\u{1F331}")
        let (reader, relays) = community([
            entry, post,
            try ann.raw(0, at: 1, [], #"{"name":"Ann"}"#),
            try cat.raw(7, at: 210, [["a", address]], "\u{1F64F}"),
            gone, try cat.raw(5, at: 212, [["e", gone.id]]),
            try ann.raw(7, at: 213, [["e", post.id]], "\u{2728}"),
            try cat.raw(1111, at: 220, [["A", address], ["a", address], ["k", "36669"]], "Lovely."),
            try bob.raw(1111, at: 222, [["A", address], ["e", String(repeating: "b", count: 64)], ["k", "1111"]], "To a comment."),
            try cat.raw(1, at: 221, [["e", post.id, "", "root"]], "Same here."),
        ])
        let loaded = await reader.refresh()
        let feed = try XCTUnwrap(loaded)
        let before = relays.asked.count
        let details = await reader.details(for: feed.posts)
        XCTAssertEqual(details.profiles[ann.pubkey]?.name, "Ann")
        XCTAssertEqual(details.profiles[bob.pubkey]?.name, DisplayName.shortKey(bob.pubkey))
        XCTAssertEqual(details.reactions[entry.id]?.counts, [1, 0, 0, 0, 0])
        XCTAssertEqual(details.reactions[post.id]?.counts, [0, 0, 1, 0, 0], "one withdrawn")
        XCTAssertEqual(details.replyCounts, [entry.id: 2, post.id: 1])
        XCTAssertEqual(relays.asked.count - before, 8, "one request per relay, and one for deletions")
    }

    func testNoPostsAsksNothing() async throws {
        let (reader, relays) = community([])
        let details = await reader.details(for: [])
        XCTAssertEqual(details, PostDetails())
        XCTAssertTrue(relays.asked.isEmpty)
    }

    func testThreadsUnderEntriesAndNotes() async throws {
        let ann = try Person(), bob = try Person()
        let entry = try ann.entry(at: 200).event, post = try note(ann, at: 100)
        let address = "36669:\(ann.pubkey):\(testDay)"
        let comment = try bob.raw(1111, at: 210, [["A", address], ["a", address], ["k", "36669"]], "Lovely.")
        let reply = try bob.raw(1, at: 110, [["e", post.id, "", "root"]], "Same here.")
        let gone = try bob.raw(1, at: 111, [["e", post.id, "", "root"]], "Deleted.")
        let (reader, _) = community([entry, post, comment, reply, gone, try bob.raw(5, at: 112, [["e", gone.id]]),
                                 try bob.raw(0, at: 1, [], #"{"name":"Bob"}"#)])
        let loaded = await reader.refresh()
        for (id, replyID) in [(entry.id, comment.id), (post.id, reply.id)] {
            let parent = try XCTUnwrap(loaded?.posts.first { $0.id == id })
            let thread = await reader.thread(under: parent)
            XCTAssertEqual(thread?.thread.replies.map(\.id), [replyID])
            XCTAssertEqual(thread?.profiles[bob.pubkey]?.name, "Bob")
            XCTAssertEqual(thread?.mayBeMissingReplies, false)
        }
    }

    /// It was public when the feed loaded. One relay knows better by the time
    /// the thread opens.
    func testAThreadDoesntOpenOnADayThatTurnedPrivateOrWasDeleted() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 200).event, post = try note(ann, at: 100)
        for change in [try ann.privateEntry(at: 300).event, try ann.deleteDay(at: 300).event] {
            let (reader, relays) = community([entry])
            let loaded = await reader.refresh()
            let shown = try XCTUnwrap(loaded?.posts.first)
            send(change, to: relays, only: [wine])
            let thread = await reader.thread(under: shown)
            XCTAssertNil(thread)
        }
        let (reader, relays) = community([post])
        let loaded = await reader.refresh()
        let shown = try XCTUnwrap(loaded?.posts.first)
        send(try ann.raw(5, at: 300, [["e", post.id]]), to: relays, only: [nos])
        let thread = await reader.thread(under: shown)
        XCTAssertNil(thread)
    }

    /// Edited since the feed loaded, and still public: the new words show.
    func testAThreadShowsTheNewestVersion() async throws {
        let ann = try Person()
        let edited = try ann.entry(at: 300, [], "New words.").event
        let (reader, relays) = community([try ann.entry(at: 200).event])
        let loaded = await reader.refresh()
        let shown = try XCTUnwrap(loaded?.posts.first)
        send(edited, to: relays, only: [nos])
        let thread = await reader.thread(under: shown)
        XCTAssertEqual(thread?.post.id, edited.id)
    }

    /// A full answer, or more than can be listed, means some are missing.
    func testAThreadWithTooManyRepliesSaysSo() async throws {
        let ann = try Person(), bob = try Person()
        let post = try note(ann, at: 100)
        let replies = try (0...500).map { try bob.raw(1, at: 110 + $0, [["e", post.id, "", "root"]], "Same.") }
        for (parts, count, missing) in [([replies[..<250], replies[250..<499]], 499, false),
                                        ([replies[..<500]], 500, true),
                                        ([replies[..<250], replies[250...]], 500, true)] {
            let (reader, relays) = community([post])
            for (name, part) in zip(all, parts) { relays.change(name) { $0.events += part } }
            let loaded = await reader.refresh()
            let thread = await reader.thread(under: try XCTUnwrap(loaded?.posts.first))
            XCTAssertEqual(thread?.thread.replies.count, count)
            XCTAssertEqual(thread?.mayBeMissingReplies, missing)
        }
    }

    func testAThreadStillOpensOfflineAndSaysRepliesMayBeMissing() async throws {
        let ann = try Person()
        let (reader, relays) = community([try ann.entry(at: 200).event])
        let loaded = await reader.refresh()
        for name in all { relays.change(name) { $0.behavior = .refuses } }
        let thread = await reader.thread(under: try XCTUnwrap(loaded?.posts.first))
        XCTAssertEqual(thread?.mayBeMissingReplies, true)
        XCTAssertEqual(thread?.thread.replies.count, 0)
    }

    /// Audit P1: quoting an old public version, by ID or by address, can't
    /// bring it back.
    func testQuotesCantBringBackAPrivateDay() async throws {
        let ann = try Person()
        let old = try ann.entry(at: 100).event
        let (reader, relays) = community([old])
        let references: [NostrReference] = [.event(id: old.id), .address(kind: 36669, pubkey: ann.pubkey, identifier: testDay)]
        for reference in references {
            let post = await reader.quoted(reference)
            XCTAssertEqual(post?.id, old.id)
        }
        send(try ann.privateEntry(at: 200).event, to: relays, only: [primal])
        for reference in references {
            let post = await reader.quoted(reference)
            XCTAssertNil(post)
        }
    }

    func testQuotedNotes() async throws {
        let ann = try Person()
        // A quoted note needs no gratitude tag.
        let kept = try ann.raw(1, at: 100), gone = try ann.raw(1, at: 101), reaction = try ann.raw(7, at: 102)
        let (reader, _) = community([kept, gone, reaction, try ann.raw(5, at: 103, [["e", gone.id]])])
        let shown = await reader.quoted(.event(id: kept.id))
        XCTAssertEqual(shown?.id, kept.id)
        for id in [gone.id, reaction.id, String(repeating: "a", count: 64)] {
            let post = await reader.quoted(.event(id: id))
            XCTAssertNil(post)
        }
        let profile = await reader.quoted(.profile(pubkey: ann.pubkey))
        XCTAssertNil(profile)
    }

    /// Their qualifying posts, and nothing else from their history.
    func testOnePersonsPosts() async throws {
        let ann = try Person(), bob = try Person()
        let entry = try ann.entry(at: 200).event, tagged = try note(ann, at: 100)
        let (reader, relays) = community([entry, tagged, try ann.raw(1, at: 150, [], "Not for Community."),
                                      try note(bob, at: 160), try bob.entry(at: 170).event])
        let person = reader.reader(for: ann.pubkey)
        let posts = await person.refresh()
        XCTAssertEqual(posts?.posts.map(\.id), [entry.id, tagged.id])
        // The same connections, and the same memory of private days.
        XCTAssertEqual(relays.sockets.count, 4)
        await reader.setOwnPrivateDays([testDay], author: ann.pubkey)
        let after = await person.refresh()
        XCTAssertEqual(after?.posts.map(\.id), [tagged.id])
    }

    /// Only a refresh asks a silent relay again before its rest is over.
    func testOpeningAPersonDoesntWaitForASilentRelayAgain() async throws {
        let ann = try Person()
        let relays = FakeRelays(Dictionary(uniqueKeysWithValues: all.map { ($0, .init()) }))
        let events = [try ann.entry(at: 200).event]
        for name in all { relays.change(name) { $0.events = events } }
        relays.change(nos) { $0.behavior = .silent }
        let reader = CommunityReader(tags: ["grateful"], now: { testNow }, relays: all, quorum: .community,
                                     connector: relays, timeout: .milliseconds(300))
        _ = await reader.refresh()
        func askedNos() -> Int { relays.asked.filter { $0.relay == nos }.count }
        let before = askedNos()
        let person = reader.reader(for: ann.pubkey)
        let opened = await person.refresh()
        XCTAssertEqual(opened?.posts.count, 1)
        XCTAssertEqual(askedNos(), before)
        _ = await person.refresh()
        XCTAssertGreaterThan(askedNos(), before)
    }

    func testProfiles() throws {
        let ann = try Person(), bob = try Person()
        func profile(_ json: String) throws -> PublicProfile { PublicProfile(pubkey: ann.pubkey, from: [try ann.sign(0, at: 1, [], json)]) }
        XCTAssertEqual(try profile(#"{"name":"Ann","about":" Hi. ","picture":"https://example.com/a.jpg"}"#),
                       PublicProfile(pubkey: ann.pubkey, from: [try ann.sign(0, at: 1, [], #"{"picture":"https://example.com/a.jpg","about":"Hi.","name":"Ann"}"#)]))
        XCTAssertEqual(try profile(#"{"name":"  ","display_name":"Annie"}"#).name, "Annie")
        XCTAssertEqual(try profile(#"{"name":7,"about":"Still here."}"#).about, "Still here.")
        for bad in ["", "null", "[]", "not json", #"{"name":{}}"#] {
            XCTAssertEqual(try profile(bad).name, DisplayName.shortKey(ann.pubkey), bad)
        }
        for address in ["http://example.com/a.jpg", "data:image/png;base64,AAAA", "file:///etc/passwd", "javascript:alert(1)", "https://a@evil.com/x"] {
            XCTAssertNil(try profile(#"{"picture":"\#(address)"}"#).picture, address)
        }
        XCTAssertEqual(try profile(#"{"about":"\#(String(repeating: "a", count: 9000))"}"#).about.count, 500)
        XCTAssertEqual(try profile(#"{"about":"a\u202Eb"}"#).about, "ab")
        // The newest wins, and only the person's own.
        let events = [try ann.sign(0, at: 2, [], #"{"name":"New"}"#), try ann.sign(0, at: 1, [], #"{"name":"Old"}"#),
                      try bob.sign(0, at: 3, [], #"{"name":"Bob"}"#), try ann.sign(1, at: 4, [], #"{"name":"Not a profile"}"#)]
        for order in permutations(events) { XCTAssertEqual(PublicProfile(pubkey: ann.pubkey, from: order).name, "New") }
    }
}
