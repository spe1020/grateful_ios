import XCTest
import NostrCore
@testable import CommunityCore

private let all = [damus, nos, primal, wine]
private let tags: Set<String> = ["grateful", "gratefulday"]

private func reader(_ relays: FakeRelays, timeout: Duration = .seconds(10)) -> CommunityReader {
    CommunityReader(tags: tags, now: { testNow }, relays: all, quorum: .community, connector: relays, timeout: timeout)
}

private func same(_ events: [NostrEvent], cap: Int = .max) -> FakeRelays {
    FakeRelays(Dictionary(uniqueKeysWithValues: all.map { ($0, .init(events: events, cap: cap)) }))
}

private func note(_ person: Person, at: Int, _ words: String = "Thankful.") throws -> NostrEvent {
    try person.raw(1, at: at, [["t", "grateful"]], words)
}

/// Every page down to the end of the feed.
private func readAll(_ reader: CommunityReader) async -> [CommunityFeed] {
    var pages: [CommunityFeed] = []
    while let page = pages.isEmpty ? await reader.refresh() : await reader.loadEarlier() {
        pages.append(page)
        if !page.hasEarlier || pages.count == 60 { break }
    }
    return pages
}

final class CommunityReaderTests: XCTestCase {
    func testMixesEntriesAndNotesNewestFirst() async throws {
        let ann = try Person(), bob = try Person()
        let entry = try ann.entry(at: 200).event
        let notes = [try note(bob, at: 300), try note(bob, at: 100)]
        let feed = await reader(same([entry] + notes)).refresh()
        XCTAssertEqual(feed?.posts.map(\.id), [notes[0].id, entry.id, notes[1].id])
        XCTAssertEqual(feed?.state, .loaded)
        XCTAssertEqual(feed?.mayBeMissingPosts, false)
    }

    func testNothingConnectsBeforeTheFirstLoadAndCloseClosesEverything() async throws {
        let relays = same([])
        let reader = reader(relays)
        await reader.setOwnPrivateDays([testDay], author: try Person().pubkey)
        XCTAssertTrue(relays.sockets.isEmpty)
        _ = await reader.refresh()
        XCTAssertEqual(relays.sockets.count, 4)
        await reader.close()
        XCTAssertTrue(relays.sockets.allSatisfy(\.isClosed))
        let again = await reader.refresh()
        XCTAssertEqual(again?.state, .quiet)
    }

    func testAnOldPublicCopyOfAPrivateDayNeverShowsAndIsNotHintedAt() async throws {
        let ann = try Person(), bob = try Person()
        let old = try ann.entry(at: 100).event, new = try ann.privateEntry(at: 200).event
        var setup: [String: FakeRelays.Relay] = [:]
        for name in all { setup[name] = .init(events: [old, try note(bob, at: 50)]) }
        setup[wine]!.events[0] = new
        let feed = await reader(FakeRelays(setup)).refresh()
        XCTAssertEqual(feed?.posts.map(\.author), [bob.pubkey])
        XCTAssertEqual(feed?.mayBeMissingPosts, false)
    }

    func testDeletedNotesDontShow() async throws {
        let ann = try Person()
        let gone = try note(ann, at: 100), kept = try note(ann, at: 90)
        let deletion = try ann.raw(5, at: 110, [["e", gone.id]])
        let feed = await reader(same([gone, kept, deletion])).refresh()
        XCTAssertEqual(feed?.posts.map(\.id), [kept.id])
    }

    /// A busy relay has newer posts than a quiet one's oldest. The website
    /// skips them; here every post appears exactly once, in order.
    func testNoPostIsSkippedWhenRelaysHoldDifferentPosts() async throws {
        let ann = try Person()
        var setup: [String: FakeRelays.Relay] = Dictionary(uniqueKeysWithValues: all.map { ($0, .init(cap: 10)) })
        var posts: [NostrEvent] = []
        for i in 0..<120 {
            let post = try note(ann, at: 1000 + i)
            posts.append(post)
            setup[nos]!.events.append(post)
        }
        for i in 0..<12 {
            let post = try note(ann, at: 1000 + i * 10, "From the quiet relay.")
            posts.append(post)
            setup[primal]!.events.append(post)
        }
        let pages = await readAll(reader(FakeRelays(setup)))
        XCTAssertEqual(pages.last?.posts.count, posts.count)
        XCTAssertEqual(Set(pages.last?.posts.map(\.id) ?? []), Set(posts.map(\.id)))
        XCTAssertEqual(pages.last?.hasEarlier, false)
    }

    /// "Show earlier" only adds below: what's on screen never moves.
    func testEarlierPostsAreAddedBelow() async throws {
        let ann = try Person()
        let pages = await readAll(reader(same(try (0..<70).map { try note(ann, at: 1000 + $0) }, cap: 20)))
        XCTAssertGreaterThan(pages.count, 2)
        for (a, b) in zip(pages, pages.dropFirst()) {
            XCTAssertEqual(Array(b.posts.prefix(a.posts.count)), a.posts)
        }
        XCTAssertEqual(pages.last?.posts.count, 70)
    }

    /// A page that ends in the middle of a second, at each page size.
    func testPostsFromTheSameSecondAreAllRead() async throws {
        let ann = try Person()
        let posts = try (0..<30).map { try note(ann, at: 1000 + $0 / 3, "\($0)") }
        for cap in [3, 4, 5, 7] {
            let pages = await readAll(reader(same(posts, cap: cap)))
            XCTAssertEqual(pages.last?.posts.count, 30, "page size \(cap)")
        }
    }

    /// Far-future posts mustn't fill the first page and hide the real ones.
    func testPostsDatedAheadDontHideTheRest() async throws {
        let ann = try Person(), bob = try Person()
        let ahead = try (0..<120).map { try note(bob, at: testNow + 100_000 + $0) }
        let real = try note(ann, at: 100)
        let feed = await reader(same(ahead + [real], cap: 10)).refresh()
        XCTAssertEqual(feed?.posts.map(\.id), [real.id])
    }

    func testOneSharedNoteAndEntryForADayShowsTheEntryOnly() async throws {
        let ann = try Person()
        let entry = try ann.entry(at: 1_796_970_000).event
        let shared = try ann.raw(1, at: 1_796_970_010, [["t", "gratefulday"], ["day", "345"]])
        let feed = await reader(same([entry, shared])).refresh()
        XCTAssertEqual(feed?.posts.map(\.id), [entry.id])
    }

    // MARK: When relays don't answer

    func testQuietNeedsEnoughAnswers() async throws {
        for (down, state) in [([], CommunityFeed.State.quiet), ([damus], .quiet), ([damus, wine], .quiet),
                              ([damus, nos], .failed), (all, .failed)] {
            let relays = same([])
            for name in down { relays.change(name) { $0.behavior = .refuses } }
            let feed = await reader(relays).refresh()
            XCTAssertEqual(feed?.state, state, "\(down)")
            XCTAssertEqual(feed?.mayBeMissingPosts, state == .failed, "\(down)")
        }
    }

    func testEntriesAreHeldBackButNotesShowWhenTooFewAnswer() async throws {
        let ann = try Person(), bob = try Person()
        let relays = same([try ann.entry(at: 200).event, try note(bob, at: 100)])
        for name in [damus, nos] { relays.change(name) { $0.behavior = .refuses } }
        let feed = await reader(relays).refresh()
        XCTAssertEqual(feed?.posts.map(\.author), [bob.pubkey])
        XCTAssertEqual(feed?.mayBeMissingPosts, true)
    }

    func testAFailedRefreshKeepsTheScreenAndALaterOneRecovers() async throws {
        let ann = try Person(), bob = try Person()
        let relays = same([try ann.entry(at: 200).event, try note(bob, at: 100)])
        let reader = reader(relays)
        let first = await reader.refresh()
        XCTAssertEqual(first?.posts.count, 2)
        // All down, then only nostr.wine up.
        for up in [[], [wine]] {
            for name in all { relays.change(name) { $0.behavior = up.contains(name) ? .answers : .refuses } }
            let failed = await reader.refresh()
            XCTAssertEqual(failed?.state, .failed)
            XCTAssertEqual(failed?.posts, first?.posts)
        }
        for name in all { relays.change(name) { $0.behavior = .answers } }
        let back = await reader.refresh()
        XCTAssertEqual(back, first)
    }

    /// Too few relays for any entry to pass, but one has the private version.
    func testAFailedRefreshStillRemovesADayThatTurnedPrivate() async throws {
        let ann = try Person(), bob = try Person()
        let other = try note(bob, at: 100)
        let relays = same([try ann.entry(at: 200).event, other])
        let reader = reader(relays)
        _ = await reader.refresh()
        let new = try ann.privateEntry(at: 300).event
        for name in all { relays.change(name) { $0.behavior = name == wine ? .answers : .refuses; $0.events = [new, other] } }
        let feed = await reader.refresh()
        XCTAssertEqual(feed?.posts.map(\.id), [other.id])
    }

    /// Made private on this iPhone while further down the feed: it goes with
    /// the next load, not only with a refresh.
    func testLoadingEarlierRemovesADayMadePrivateHere() async throws {
        let ann = try Person(), bob = try Person()
        let entry = try ann.entry(at: 5000).event
        let reader = reader(same([entry] + (try (0..<60).map { try note(bob, at: 1000 + $0) }), cap: 20))
        let first = await reader.refresh()
        XCTAssertEqual(first?.posts.first?.id, entry.id)
        await reader.setOwnPrivateDays([testDay], author: ann.pubkey)
        let more = await reader.loadEarlier()
        XCTAssertEqual(more?.posts.map(\.author).contains(ann.pubkey), false)
        XCTAssertGreaterThan(more?.posts.count ?? 0, first?.posts.count ?? 0)
    }

    /// A relay that comes back doesn't push posts in above the reader.
    func testARelayThatRecoversOnlyAddsBelow() async throws {
        let ann = try Person()
        let relays = same(try (0..<60).map { try note(ann, at: 1000 + $0 * 2) }, cap: 20)
        let extra = try (0..<60).map { try note(ann, at: 1001 + $0 * 2, "Only on primal.") }
        relays.change(primal) { $0.events = extra; $0.behavior = .refuses }
        let reader = reader(relays)
        let first = await reader.refresh()
        relays.change(primal) { $0.behavior = .answers }
        let second = await reader.loadEarlier()
        let shown = try XCTUnwrap(first?.posts), more = try XCTUnwrap(second?.posts)
        XCTAssertEqual(Array(more.prefix(shown.count)), shown)
        XCTAssertTrue(more.contains { $0.content == "Only on primal." })
    }

    /// As nos.lol did on 2026-12-18: it accepts the connection, then hangs.
    /// It's asked for its first two pages and never again in this pass, so
    /// the load takes one deadline however many steps it has.
    func testASilentRelayCostsOneDeadlineNotOnePerStep() async throws {
        let ann = try Person(), bob = try Person()
        let relays = same([try ann.entry(at: 2000).event] + (try (0..<40).map { try note(bob, at: 1000 + $0) }), cap: 10)
        relays.change(nos) { $0.behavior = .silent }
        let reader = reader(relays, timeout: .milliseconds(300))
        let asked = { relays.asked.filter { $0.relay == nos }.count }
        let first = await reader.refresh()
        XCTAssertEqual(first?.posts.first?.author, ann.pubkey, "two others answered")
        XCTAssertEqual(asked(), 2)
        let more = await reader.loadEarlier()
        XCTAssertGreaterThan(more?.posts.count ?? 0, first?.posts.count ?? 0)
        XCTAssertEqual(asked(), 2)
        // A refresh tries it again.
        relays.change(nos) { $0.behavior = .answers }
        let back = await reader.refresh()
        XCTAssertGreaterThan(asked(), 2)
        XCTAssertEqual(back?.mayBeMissingPosts, false)
    }

    func testOnlyTheNewestLoadCounts() async throws {
        let ann = try Person()
        let relays = same([try note(ann, at: 100)])
        relays.change(damus) { $0.behavior = .silent }
        let reader = reader(relays, timeout: .milliseconds(300))
        let first = Task { await reader.refresh() }
        for _ in 0..<200 where relays.asked.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        let second = await reader.refresh()
        let old = await first.value
        XCTAssertNil(old)
        XCTAssertEqual(second?.posts.count, 1)
    }

    /// No relay may learn who is reading: own days are never asked about, and
    /// nothing is ever published.
    func testOnlyReadsAreSent() async throws {
        let ann = try Person()
        let relays = same([try ann.entry(at: 100).event])
        let reader = reader(relays)
        _ = await reader.refresh()
        let sent = relays.sockets.flatMap(\.sent)
        XCTAssertFalse(sent.isEmpty)
        XCTAssertTrue(sent.allSatisfy { $0.hasPrefix(#"["REQ","#) || $0.hasPrefix(#"["CLOSE","#) })
    }
}
