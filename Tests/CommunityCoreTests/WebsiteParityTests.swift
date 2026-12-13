import XCTest
import NostrCore
@testable import CommunityCore

/// The same signed events through the website's own code and through this
/// module (Fixtures/community_cases.json, from scripts/fixtures/community.ts).
final class WebsiteParityTests: XCTestCase {
    struct Cases: Decodable {
        struct Reply: Decodable { let name: String; let event: NostrEvent; let isReply: Bool; let root: String? }
        struct Punctuation: Decodable { let raw, url, trailing: String }
        struct Reference: Decodable { let written: String; let profile, event, address: String? }
        let websiteTags: [String]
        let maxHashtags: Int
        let notes: [NostrEvent]
        let included: [String]
        let entry: NostrEvent
        let merged: [String]
        let replies: [Reply]
        let reactions: [NostrEvent]
        let reactionEmoji: [String]
        let reactionCounts: [Int]
        let otherReactions: Int
        let punctuation: [Punctuation]
        let references: [Reference]
    }

    func load() throws -> Cases {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/community_cases", withExtension: "json"))
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    func verified(_ events: [NostrEvent]) throws -> [VerifiedEvent] { try events.map { try XCTUnwrap(VerifiedEvent($0)) } }

    func testTheSameNotesGetIn() throws {
        let cases = try load()
        XCTAssertEqual(NoteRules.websiteTags, Set(cases.websiteTags))
        XCTAssertEqual(NoteRules.maxHashtags, cases.maxHashtags)
        let rules = NoteRules(tags: Set(cases.websiteTags))
        let posts = try verified(cases.notes).compactMap { rules.post($0, deletions: Deletions(), now: testNow) }
        XCTAssertEqual(posts.map(\.id), cases.included)
        XCTAssertLessThan(posts.count, cases.notes.count)

        let entry = try XCTUnwrap(VerifiedEvent(cases.entry))
        let shown = try XCTUnwrap(decide(try XCTUnwrap(EntryAddress(of: entry)), [entry]).shown)
        XCTAssertEqual(Feed.merge(posts + [shown]).map(\.id), cases.merged)
    }

    func testTheSameReplies() throws {
        let cases = try load()
        let note = try XCTUnwrap(NoteRules.readable(XCTUnwrap(VerifiedEvent(cases.notes[0])), deletions: Deletions(), now: testNow, limits: DisplayLimits()))
        for c in cases.replies {
            let event = try XCTUnwrap(VerifiedEvent(c.event))
            XCTAssertEqual(NoteReferences(event)?.root, c.root, c.name)
            XCTAssertEqual(NoteReferences.isReply(event, to: note.id), c.isReply, c.name)
        }
        let thread = ReplyThread(under: note, from: try verified(cases.replies.map(\.event)), deletions: Deletions(), now: testNow)
        XCTAssertEqual(thread.replies.map(\.id), cases.replies.filter(\.isReply).map(\.event.id))
    }

    func testTheSameReactionCounts() throws {
        let cases = try load()
        XCTAssertEqual(ReactionCounts.emoji, cases.reactionEmoji)
        let note = try XCTUnwrap(NoteRules.readable(XCTUnwrap(VerifiedEvent(cases.notes[0])), deletions: Deletions(), now: testNow, limits: DisplayLimits()))
        let totals = ReactionCounts(for: note, from: try verified(cases.reactions), deletions: Deletions())
        XCTAssertEqual(totals.counts, cases.reactionCounts)
        XCTAssertEqual(totals.others, cases.otherReactions)
    }

    func testTheSameLinkEndingsAndReferences() throws {
        let cases = try load()
        for c in cases.punctuation {
            let (url, trailing) = PostText.splitTrailingPunctuation(c.raw)
            XCTAssertEqual([url, trailing], [c.url, c.trailing])
        }
        for c in cases.references {
            let expected: NostrReference
            if let pubkey = c.profile { expected = .profile(pubkey: pubkey) }
            else if let id = c.event { expected = .event(id: id) }
            else {
                let p = try XCTUnwrap(c.address).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                expected = .address(kind: try XCTUnwrap(Int(p[0])), pubkey: p[1], identifier: p[2])
            }
            XCTAssertEqual(NostrReference(bech32: c.written), expected)
            let part: PostText.Part = if case .profile(let pubkey) = expected { .mention(pubkey: pubkey) }
                else { .quote(expected, written: "nostr:\(c.written)") }
            XCTAssertEqual(PostText.parts("See nostr:\(c.written)."), [.text("See "), part, .text(".")])
        }
    }
}
