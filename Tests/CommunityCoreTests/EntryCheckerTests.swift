import XCTest
import NostrCore
@testable import CommunityCore

private func checker(_ relays: FakeRelays, timeout: Duration = .seconds(10)) -> EntryChecker {
    var links: [String: RelayLink] = [:]
    for name in [damus, nos, primal, wine] { links[name] = RelayLink(url: URL(string: name)!, connector: relays) }
    return EntryChecker(links: links, quorum: .community, timeout: timeout)
}

private func everywhere(_ events: [NostrEvent]) -> [String: FakeRelays.Relay] {
    Dictionary(uniqueKeysWithValues: [damus, nos, primal, wine].map { ($0, FakeRelays.Relay(events: events)) })
}

private func decide(_ relays: FakeRelays, _ ann: Person, seen: [VerifiedEvent], timeout: Duration = .seconds(10)) async -> EntryGate.Decision? {
    let checker = checker(relays, timeout: timeout)
    await checker.remember(seen)
    return await checker.check([ann.address], now: testNow)[ann.address]
}

final class EntryCheckerTests: XCTestCase {
    func testAPublicEntryShows() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        let decision = await decide(FakeRelays(everywhere([entry.event])), ann, seen: [entry])
        XCTAssertEqual(decision?.shown?.id, entry.id)
    }

    /// The reason this exists: the feed got an old public copy, and the newer
    /// private one is on one relay only, whichever it is.
    func testANewerPrivateVersionOnAnyOneRelayHidesTheEntry() async throws {
        let ann = try Person()
        let old = try ann.entry(at: 100), new = try ann.privateEntry(at: 200)
        for holder in [damus, nos, primal, wine] {
            var relays = everywhere([old.event])
            relays[holder]!.events = [new.event]
            let decision = await decide(FakeRelays(relays), ann, seen: [old])
            XCTAssertEqual(decision, .hidden, holder)
        }
    }

    func testADeletionOnAnyOneRelayHidesTheEntry() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        for deletion in [try ann.deleteDay(at: 200), try ann.sign(5, at: 200, [["e", entry.id]])] {
            for holder in [damus, nos, primal, wine] {
                var relays = everywhere([entry.event])
                relays[holder]!.events.append(deletion.event)
                let decision = await decide(FakeRelays(relays), ann, seen: [entry])
                XCTAssertEqual(decision, .hidden, holder)
            }
        }
    }

    /// The lookup finds a newer public version, deleted by ID alone. Nobody
    /// had asked about that ID yet.
    func testADeletionOfAVersionFoundByTheLookupCounts() async throws {
        let ann = try Person()
        let old = try ann.entry(at: 100), new = try ann.entry(at: 200, [], "Newer words.")
        let deletion = try ann.sign(5, at: 300, [["e", new.id]])
        let decision = await decide(FakeRelays(everywhere([new.event, deletion.event])), ann, seen: [old])
        XCTAssertEqual(decision, .hidden)
    }

    /// C17: the feed's own copy counts even when no relay returns it.
    func testTheFeedsOwnCopyIsPartOfTheLookup() async throws {
        let ann = try Person()
        let old = try ann.entry(at: 100), new = try ann.privateEntry(at: 200)
        let decision = await decide(FakeRelays(everywhere([old.event])), ann, seen: [new, old])
        XCTAssertEqual(decision, .hidden)
    }

    func testTwoOfTheThreeMustAnswer() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        let cases: [(down: [String], shows: Bool)] = [
            ([], true), ([damus], true), ([nos], true), ([primal], true), ([wine], true), ([damus, wine], true),
            ([damus, nos], false), ([nos, primal], false), ([damus, primal], false), ([damus, nos, primal, wine], false),
        ]
        for behavior in [FakeRelays.Behavior.refuses, .dropsAfterEvents] {
            for (down, shows) in cases {
                var relays = everywhere([entry.event])
                for name in down { relays[name]!.behavior = behavior }
                let decision = await decide(FakeRelays(relays), ann, seen: [entry])
                XCTAssertEqual(decision?.shown?.id, shows ? entry.id : nil, "\(down)")
                if !shows { XCTAssertEqual(decision, .heldBack(.tooFewRelaysAnswered), "\(down)") }
            }
        }
    }

    /// C34: refused, then silent on the second try, is not an answer.
    func testARetryThatHangsDoesntCount() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        for (down, shows) in [([damus], true), ([damus, nos], false)] {
            var relays = everywhere([entry.event])
            for name in down {
                relays[name]!.failingConnections = 1
                relays[name]!.behavior = .silent
            }
            let fakes = FakeRelays(relays)
            let decision = await decide(fakes, ann, seen: [entry], timeout: .milliseconds(500))
            if shows {
                XCTAssertEqual(decision?.shown?.id, entry.id)
            } else {
                XCTAssertEqual(decision, .heldBack(.tooFewRelaysAnswered))
            }
            for name in down { XCTAssertEqual(fakes.opened(name), 2) }
        }
    }

    /// C17: an answer with something unreadable in it doesn't count, but what
    /// it did return still hides.
    func testUnreadableAnswersDontCountButStillHide() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        var relays = everywhere([entry.event])
        for name in [nos, primal] { relays[name]!.extraMessages = [#"["EVENT","ID",{"kind":36669}]"#] }
        let heldBack = await decide(FakeRelays(relays), ann, seen: [entry])
        XCTAssertEqual(heldBack, .heldBack(.tooFewRelaysAnswered))
        relays[nos]!.events.append(try ann.privateEntry(at: 200).event)
        let hidden = await decide(FakeRelays(relays), ann, seen: [entry])
        XCTAssertEqual(hidden, .hidden)
    }

    func testASlowRelayIsWaitedForUpToTheDeadline() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        var relays = everywhere([entry.event])
        relays[wine]!.behavior = .silent
        let start = ContinuousClock.now
        let decision = await decide(FakeRelays(relays), ann, seen: [entry], timeout: .milliseconds(200))
        XCTAssertEqual(decision?.shown?.id, entry.id)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(200))
    }

    /// Once a newer private version has been seen, an old copy can't come
    /// back when the relay that had the private one is down.
    func testNeverGoesBackwards() async throws {
        let ann = try Person()
        let old = try ann.entry(at: 100), new = try ann.privateEntry(at: 200)
        var setup = everywhere([old.event])
        setup[nos]!.events = [new.event]
        let relays = FakeRelays(setup)
        let checker = checker(relays)
        await checker.remember([old])
        let first = await checker.check([ann.address], now: testNow)
        relays.change(nos) { $0.events = [old.event] }
        await checker.remember([old])
        let second = await checker.check([ann.address], now: testNow)
        XCTAssertEqual(first, [ann.address: .hidden])
        XCTAssertEqual(second, [ann.address: .hidden])
    }

    func testOwnPrivateDaysNeverShowAndAreNeverAskedAbout() async throws {
        let ann = try Person(), bob = try Person()
        let mine = try ann.entry(at: 100), theirs = try bob.entry(at: 100)
        let relays = FakeRelays(everywhere([mine.event, theirs.event]))
        let checker = checker(relays)
        await checker.remember([mine, theirs])
        await checker.setOwnPrivateDays([ann.address])
        let decisions = await checker.check([ann.address, bob.address], now: testNow)
        XCTAssertEqual(decisions[ann.address], .hidden)
        XCTAssertEqual(decisions[bob.address]?.shown?.id, theirs.id)
        XCTAssertFalse(relays.asked.contains { "\($0.filters)".contains(ann.pubkey) })
    }

    /// C17: the version that matters may be from any time.
    func testLookupsHaveNoDateLimit() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 100)
        let relays = FakeRelays(everywhere([entry.event]))
        _ = await decide(relays, ann, seen: [entry])
        XCTAssertFalse(relays.asked.isEmpty)
        XCTAssertTrue(relays.asked.allSatisfy { $0.filters.allSatisfy { $0["since"] == nil && $0["until"] == nil } })
    }

    /// Too many deletions to fit one answer: it's split until it fits.
    func testAFullAnswerIsSplit() async throws {
        let people = try (0..<6).map { _ in try Person() }
        let entries = try people.map { try $0.entry(at: 100) }
        // Harmless deletions, older than the entries, enough to fill a filter.
        let noise = try people.flatMap { p in try (1...15).map { try p.deleteDay(at: $0) } }
        let gone = try people[5].deleteDay(at: 200)
        let relays = FakeRelays(everywhere(entries.map(\.event) + noise.map(\.event) + [gone.event]))
        let checker = checker(relays)
        await checker.remember(entries)
        let decisions = await checker.check(people.map(\.address), now: testNow)
        for i in 0..<5 { XCTAssertEqual(decisions[people[i].address]?.shown?.id, entries[i].id) }
        XCTAssertEqual(decisions[people[5].address], .hidden)
        XCTAssertGreaterThan(relays.asked.count, 4)
    }

    /// Even one entry's answer is full: there may be more, so it's held back.
    func testAnAnswerThatCantBeSplitDoesntCount() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 1000)
        let noise = try (1...60).map { try ann.deleteDay(at: $0) }
        let decision = await decide(FakeRelays(everywhere([entry.event] + noise.map(\.event))), ann, seen: [entry])
        XCTAssertEqual(decision, .heldBack(.tooFewRelaysAnswered))
    }

    func testBatchesStayWithinRelayLimits() {
        let items = (0..<30).flatMap { author in (0..<7).map { LookupItem(author: "\(author)", day: "\($0)", id: "\(author)-\($0)") } }
        let batches = LookupItem.batches(items + items)
        XCTAssertEqual(batches.flatMap { $0 }.count, items.count, "each once")
        XCTAssertEqual(Set(batches.flatMap { $0 }), Set(items))
        for batch in batches {
            XCTAssertLessThanOrEqual(batch.count, 40)
            XCTAssertLessThanOrEqual(LookupItem.filters(batch).count, 10)
        }
        // Reactions from 250 people are three requests, not thirty.
        let notes = (0..<250).map { LookupItem(author: "\($0)", day: nil, id: "n\($0)") }
        XCTAssertEqual(LookupItem.batches(notes).map(\.count), [100, 100, 50])
        XCTAssertEqual(LookupItem.batches(notes).map { LookupItem.filters($0).count }, [1, 1, 1])
    }
}
