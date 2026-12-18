import XCTest
import NostrCore
@testable import CommunityCore

/// Private entries never show (plan C6 and C11; Audit P1 to P4).
final class EntryGateTests: XCTestCase {
    func testAPublicEntryShows() throws {
        let ana = try Person()
        let entry = try ana.entry(at: 100)
        let post = try XCTUnwrap(decide(ana.address, [entry]).shown)
        XCTAssertEqual(post.content, "Old public words.")
        XCTAssertEqual(post.source, .journalEntry(day: testDay))
        XCTAssertEqual(post.author, ana.pubkey)
    }

    func testPublicThenPrivateIsHiddenInEveryArrivalOrder() throws {
        let ana = try Person()
        let versions = [try ana.entry(at: 100), try ana.entry(at: 150, [], "Edited."), try ana.privateEntry(at: 200)]
        for order in permutations(versions) {
            XCTAssertEqual(decide(ana.address, order), .hidden)
        }
        XCTAssertEqual(decide(ana.address, versions + versions), .hidden)
    }

    func testPrivateThenPublicShowsTheNewPublicVersion() throws {
        let ana = try Person()
        for order in permutations([try ana.privateEntry(at: 100), try ana.entry(at: 200, [], "Public again.")]) {
            XCTAssertEqual(decide(ana.address, order).shown?.content, "Public again.")
        }
    }

    /// C11: real encryption of 45,000 bytes is over 64 KB. A size limit
    /// applied first would drop it and bring the old public words back.
    func testAPrivateEntryOver64KBStillHidesTheOldPublicOne() throws {
        let ana = try Person()
        let big = try ana.privateEntry(at: 200, words: String(repeating: "a", count: 45_000))
        XCTAssertGreaterThan(big.event.content.utf8.count, 65_536 - 200)
        XCTAssertTrue(DisplayLimits().isOversized(big))
        for order in permutations([try ana.entry(at: 100), big]) {
            XCTAssertEqual(decide(ana.address, order), .hidden)
        }
    }

    /// A newest version that can't be shown holds the day back; the older
    /// readable one never takes its place.
    func testAnUnreadableNewestVersionHoldsTheEntryBack() throws {
        let ana = try Person()
        let old = try ana.entry(at: 100)
        let d = ["d", testDay], p = ["published_at", "1796968800"], n = ["day", "345"]
        let newest: [(VerifiedEvent, EntryGate.Reason)] = [
            (try ana.entry(at: 200, [], String(repeating: "a ", count: 40_000)), .tooLarge),
            (try ana.entry(at: 200, [["x", String(repeating: "a", count: 70_000)]]), .tooLarge),
            (try ana.entry(at: testNow + 901), .datedAhead),
            (try ana.entry(at: Int.max), .datedAhead),
            (try ana.sign(36669, at: 200, [d]), .malformed),
            (try ana.sign(36669, at: 200, [d, p]), .malformed),
            (try ana.sign(36669, at: 200, [d, n]), .malformed),
            (try ana.sign(36669, at: 200, [d, p, ["day", "367"]]), .malformed),
            (try ana.sign(36669, at: 200, [d, p, ["day", "0"]]), .malformed),
            (try ana.sign(36669, at: 200, [d, ["published_at", "-5"], n]), .malformed),
            (try ana.sign(36669, at: 200, [d, ["published_at", "99999999999999999999999"], n]), .malformed),
            (try ana.entry(at: 200, [], " \n\u{200B}\u{FEFF}\0"), .malformed),
        ]
        for (version, reason) in newest {
            for order in permutations([old, version]) {
                XCTAssertEqual(decide(ana.address, order), .heldBack(reason))
            }
        }
        XCTAssertNotNil(decide(ana.address, [try ana.entry(at: testNow + 900)]).shown, "15 minutes ahead is allowed")
    }

    func testAnyEncryptedTagIsPrivate() throws {
        let ana = try Person()
        for tag in [["encrypted", "nip44"], ["encrypted", "nip04"], ["encrypted", ""], ["encrypted"], ["encrypted", "false"], ["Encrypted", "nip44"]] {
            XCTAssertEqual(decide(ana.address, [try ana.entry(at: 100), try ana.entry(at: 200, [tag])]), .hidden, "\(tag)")
        }
    }

    func testUntaggedCiphertextIsHeldBack() throws {
        let ana = try Person()
        let shortest = try NIP44.encryptToSelf("a", privateKey: ana.key)
        XCTAssertEqual(shortest.utf8.count, 132)
        for text in [shortest, " \(shortest)\n", try NIP44.encryptToSelf(String(repeating: "b", count: 5_000), privateKey: ana.key),
                     "aGVsbG8gd29ybGQ=?iv=MTIzNDU2Nzg5MDEyMzQ1Ng=="] {
            XCTAssertEqual(decide(ana.address, [try ana.entry(at: 100), try ana.entry(at: 200, [], text)]), .heldBack(.looksEncrypted))
        }
        let long = String(repeating: "grateful ", count: 40)
        for text in [long, String(repeating: "感謝", count: 100), "https://example.com/" + String(repeating: "a", count: 200), "ok"] {
            XCTAssertNotNil(decide(ana.address, [try ana.entry(at: 200, [], text)]).shown, text)
        }
    }

    func testTiesGoToTheLowestID() throws {
        let ana = try Person()
        let versions = [try ana.entry(at: 100, [], "One."), try ana.entry(at: 100, [], "Two."), try ana.entry(at: 100, [], "Three.")]
        let lowest = versions.map(\.id).min()
        for order in permutations(versions) { XCTAssertEqual(decide(ana.address, order).shown?.id, lowest) }
    }

    /// Only what this author signed for this day counts.
    func testOtherEventsCannotChangeTheDecision() throws {
        let ana = try Person(), eve = try Person()
        let entry = try ana.entry(at: 100)
        let noise = [try eve.privateEntry(at: 900), try eve.entry(at: 900), try ana.entry(at: 900, day: "2026-12-12", [["encrypted", "nip44"]]),
                     try ana.sign(1, at: 900, [["d", testDay], ["encrypted", "nip44"]]), try ana.sign(30078, at: 900, [["d", testDay], ["encrypted"]])]
        XCTAssertEqual(decide(ana.address, noise + [entry]).shown?.id, entry.id)
        XCTAssertEqual(decide(ana.address, noise), .heldBack(.noVersionFound))
    }

    func testABadDateIsNeverShown() throws {
        let ana = try Person()
        for day in ["2026-02-29", "2026-13-01", "2026-00-10", "2026-12-32", "2026-12-1", "+026-12-11", "２０２６-12-11", "2026-12-11 ", "", "0000-01-01"] {
            XCTAssertEqual(decide(EntryAddress(author: ana.pubkey, day: day), [try ana.entry(at: 100, day: day)]), .heldBack(.malformed), day)
        }
        for day in ["2028-02-29", "2000-02-29", "2026-12-31"] {
            XCTAssertNotNil(decide(EntryAddress(author: ana.pubkey, day: day), [try ana.entry(at: 100, day: day)]).shown, day)
        }
    }

    // MARK: - Deletions

    func testDeletedDays() throws {
        let ana = try Person(), eve = try Person()
        let old = try ana.entry(at: 100), edited = try ana.entry(at: 200, [], "Edited.")
        XCTAssertEqual(decide(ana.address, [old], deletions: [try ana.deleteDay(at: 150)]), .hidden)
        XCTAssertEqual(decide(ana.address, [old], deletions: [try ana.deleteDay(at: 100)]), .hidden, "same second")
        XCTAssertEqual(decide(ana.address, [old, edited], deletions: [try ana.deleteDay(at: 150)]).shown?.id, edited.id, "published again")
        XCTAssertEqual(decide(ana.address, [old, edited], deletions: [try ana.deleteDay(at: 150), try ana.deleteDay(at: 250), try ana.deleteDay(at: 120)]), .hidden)
        // Deleting the newest by ID doesn't bring the older one back.
        XCTAssertEqual(decide(ana.address, [old, edited], deletions: [try ana.sign(5, at: 250, [["e", edited.id]])]), .hidden)
        // Someone else's request, another day's, and an event that isn't a deletion.
        let eveTags = [["a", "36669:\(ana.pubkey):\(testDay)"], ["e", old.id], ["p", ana.pubkey]]
        for useless in [try eve.sign(5, at: 900, eveTags), try ana.deleteDay(at: 900, day: "2026-12-12"), try ana.sign(1, at: 900, eveTags),
                        try ana.sign(5, at: 900, [["a"], ["e"], [], ["a", ""]])] {
            XCTAssertNotNil(decide(ana.address, [old], deletions: [useless]).shown)
        }
    }

    // MARK: - Which relays answered

    func testTwoOfTheThreeRelaysMustAnswer() throws {
        let ana = try Person()
        let entry = try ana.entry(at: 100)
        for pair in [[damus, nos], [damus, primal], [nos, primal], [damus, nos, primal, wine]] as [Set<String>] {
            XCTAssertNotNil(decide(ana.address, [entry], answered: pair).shown, "\(pair)")
        }
        for few in [[], [damus], [nos], [primal], [wine], [damus, wine], [nos, wine], [primal, wine], [wine, "wss://a.example", "wss://b.example"]] as [Set<String>] {
            XCTAssertEqual(decide(ana.address, [entry], answered: few), .heldBack(.tooFewRelaysAnswered), "\(few)")
        }
    }

    /// nostr.wine doesn't count toward the two, but what it returns does.
    func testAPrivateVersionOrDeletionFromAnyRelayHidesTheEntry() throws {
        let ana = try Person()
        let old = try ana.entry(at: 100)
        XCTAssertEqual(decide(ana.address, [old, try ana.privateEntry(at: 200)], answered: [nos, primal, wine]), .hidden)
        XCTAssertEqual(decide(ana.address, [old], deletions: [try ana.deleteDay(at: 200)], answered: [nos, primal, wine]), .hidden)
        XCTAssertEqual(decide(ana.address, [old, try ana.privateEntry(at: 200)], answered: [wine]), .hidden)
    }

    /// Every pair of relays that may hold the private version, against every
    /// pair that may answer: the old public copy never shows.
    func testEveryPairThatSavedAgainstEveryPairThatAnswered() throws {
        let ana = try Person()
        let old = try ana.entry(at: 100), hidden = try ana.privateEntry(at: 200)
        let pairs: [Set<String>] = [[damus, nos], [damus, primal], [nos, primal]]
        for saved in pairs {
            for answered in pairs {
                let versions = answered.map { saved.contains($0) ? hidden : old }
                XCTAssertEqual(decide(ana.address, versions, answered: answered), .hidden)
            }
        }
    }

    /// The rows of Audit's website probe
    /// (RESEARCH/GRATEFUL_DAY_WEB_PUBLIC_TO_PRIVATE_PROBE_2026_12_13.ts.txt)
    /// that this module can decide. What to ask the relays, with no date
    /// limit, is the reader's part (F2).
    func testAuditProbeRows() throws {
        let ana = try Person()
        let pub = try ana.entry(at: 100), priv = try ana.privateEntry(at: 200), del = try ana.deleteDay(at: 200)
        XCTAssertEqual(decide(ana.address, [pub, priv]), .hidden, "1, 6: one relay has both")
        XCTAssertEqual(decide(ana.address, [priv, pub]), .hidden, "2, 5, 7: one relay each")
        XCTAssertEqual(decide(ana.address, [pub], answered: [nos]), .heldBack(.tooFewRelaysAnswered), "3: the relay with the private one is silent")
        XCTAssertEqual(decide(ana.address, [pub], deletions: [del]), .hidden, "8: deleted")
        // Row 4, a private version on no relay we ask, can't be detected.
        XCTAssertNotNil(decide(ana.address, [pub]).shown)
    }

    // MARK: - Signatures

    func testForgedEventsAreRefused() throws {
        let ana = try Person(), eve = try Person()
        let good = try ana.raw(36669, at: 100, [["d", testDay]])
        XCTAssertNotNil(VerifiedEvent(good))
        var changes: [(inout NostrEvent) -> Void] = []
        changes.append { $0.content = "changed" }
        changes.append { $0.tags = [] }
        changes.append { $0.createdAt += 1 }
        changes.append { $0.pubkey = eve.pubkey }
        changes.append { $0.sig = String(repeating: "0", count: 128) }
        changes.append { $0.sig = "" }
        changes.append { $0.id = String(repeating: "0", count: 64) }
        changes.append { $0.id = $0.id.uppercased() }
        changes.append { $0.pubkey = String(repeating: "f", count: 64) }
        // Eve signs an event that claims to be Ana's.
        changes.append { e in
            e.pubkey = ana.pubkey
            e.content = "forged"
            e.id = NostrEvent.computeId(pubkey: e.pubkey, createdAt: e.createdAt, kind: e.kind, tags: e.tags, content: e.content)
        }
        for change in changes {
            var bad = good
            change(&bad)
            XCTAssertNil(VerifiedEvent(bad))
        }
        // Valid ID and signature over a key written in capitals.
        let capitals = ana.pubkey.uppercased()
        XCTAssertNotEqual(capitals, ana.pubkey)
        var odd = good
        odd.pubkey = capitals
        odd.id = NostrEvent.computeId(pubkey: capitals, createdAt: odd.createdAt, kind: odd.kind, tags: odd.tags, content: odd.content)
        XCTAssertNil(VerifiedEvent(odd))
    }
}
