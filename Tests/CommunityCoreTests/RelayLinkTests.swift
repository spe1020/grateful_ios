import XCTest
import NostrCore
@testable import CommunityCore

private func link(_ relay: FakeRelays.Relay) -> (RelayLink, FakeRelays) {
    let relays = FakeRelays([nos: relay])
    return (RelayLink(url: URL(string: nos)!, connector: relays), relays)
}

private func ask(_ link: RelayLink, _ filters: [RelayFilter] = [RelayFilter(kinds: [1], limit: 10)],
                 within time: Duration = .seconds(10)) async -> RelayAnswer {
    await link.ask(filters, deadline: .now + time)
}

final class RelayLinkTests: XCTestCase {
    func testAnswersAndClosesTheRequest() async throws {
        let ann = try Person()
        let events = try (1...3).map { try ann.raw(1, at: $0) }
        let (one, relays) = link(.init(events: events))
        let answer = await ask(one)
        XCTAssertEqual(answer.outcome, .answered)
        XCTAssertEqual(Set(answer.events.map(\.id)), Set(events.map(\.id)))
        XCTAssertFalse(answer.isFull)
        let socket = try XCTUnwrap(relays.sockets.first)
        for _ in 0..<200 where socket.sent.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(socket.sent.last, #"["CLOSE","c1"]"#)
    }

    func testOneConnectionCarriesManyRequests() async throws {
        let ann = try Person()
        let (one, relays) = link(.init(events: [try ann.raw(1, at: 1), try ann.raw(7, at: 2)]))
        async let notes = ask(one)
        async let reactions = ask(one, [RelayFilter(kinds: [7], limit: 10)])
        let kinds = await (notes.events.map(\.kind), reactions.events.map(\.kind))
        XCTAssertEqual(kinds.0, [1])
        XCTAssertEqual(kinds.1, [7])
        XCTAssertEqual(relays.opened(nos), 1)
    }

    func testAFullAnswerSaysSo() async throws {
        let ann = try Person()
        let (one, _) = link(.init(events: try (1...10).map { try ann.raw(1, at: $0) }))
        let answer = await ask(one)
        XCTAssertTrue(answer.isFull)
    }

    /// C17: only a fully readable answer counts.
    func testAnythingUnreadableSpoilsTheAnswerButKeepsTheRest() async throws {
        let ann = try Person()
        let good = try ann.raw(1, at: 1)
        var forged = try ann.raw(1, at: 2)
        forged.content = "Someone else's words"
        let forgedJSON = String(decoding: try JSONEncoder().encode(forged), as: UTF8.self)
        for bad in [#"["EVENT","ID",{"id":"half an event"}]"#, #"["EVENT","ID"]"#, "not json", "{}", "[]", #"["EVENT","ID",\#(forgedJSON)]"#] {
            let (one, _) = link(.init(events: [good], extraMessages: [bad]))
            let answer = await ask(one)
            XCTAssertEqual(answer.outcome, .unreadable, bad)
            XCTAssertEqual(answer.events.map(\.id), [good.id], bad)
        }
    }

    func testNoticesAndUnknownMessagesAreHarmless() async throws {
        let (one, _) = link(.init(extraMessages: [#"["NOTICE","slow down"]"#, #"["AUTH","abc"]"#, #"["COUNT","ID",{"count":1}]"#]))
        let answer = await ask(one)
        XCTAssertEqual(answer.outcome, .answered)
    }

    /// A message for a request that has ended must not touch the others.
    func testMessagesForOtherRequestsAreIgnored() async throws {
        let (one, _) = link(.init(extraMessages: [#"["EVENT","old",{"id":"x"}]"#, #"["CLOSED","old",""]"#, #"["EOSE","old"]"#]))
        let answer = await ask(one)
        XCTAssertEqual(answer.outcome, .answered)
    }

    func testUnaskedEventsAreDroppedAndAFloodIsCut() async throws {
        let ann = try Person()
        let (other, _) = link(.init(events: [try ann.raw(7, at: 1)], ignoresFilters: true))
        let unasked = await ask(other)
        XCTAssertEqual(unasked.outcome, .answered)
        XCTAssertTrue(unasked.events.isEmpty)

        let flood = try (1...12).map { try ann.raw(1, at: $0) }.map {
            #"["EVENT","ID",\#(String(decoding: try JSONEncoder().encode($0), as: UTF8.self))]"#
        }
        let (flooding, _) = link(.init(extraMessages: flood))
        let cut = await ask(flooding)
        XCTAssertEqual(cut.outcome, .unreadable)
        XCTAssertEqual(cut.events.count, 10)
    }

    func testRefusedTimedOutAndFailed() async throws {
        let (refusing, _) = link(.init(behavior: .refuses))
        let refused = await ask(refusing)
        XCTAssertEqual(refused.outcome, .refused)

        let (silent, relays) = link(.init(behavior: .silent))
        let timedOut = await ask(silent, within: .milliseconds(50))
        XCTAssertEqual(timedOut.outcome, .timedOut)
        // It never said a word, so the next request gets a new connection.
        relays.change(nos) { $0.behavior = .answers }
        // Not waited for again until it's woken, and not counted either.
        let resting = await ask(silent)
        XCTAssertEqual(resting.outcome, .timedOut)
        XCTAssertEqual(relays.opened(nos), 1)
        await silent.wake()
        let next = await ask(silent)
        XCTAssertEqual(next.outcome, .answered)
        XCTAssertEqual(relays.opened(nos), 2)

        let (down, downRelays) = link(.init(failingConnections: 9))
        let failed = await ask(down)
        XCTAssertEqual(failed.outcome, .failed)
        XCTAssertEqual(downRelays.opened(nos), 2, "one more try, and no more")
    }

    func testAFailedConnectionIsTriedOnceMore() async throws {
        let ann = try Person()
        let (one, relays) = link(.init(events: [try ann.raw(1, at: 1)], failingConnections: 1))
        let answer = await ask(one)
        XCTAssertEqual(answer.outcome, .answered)
        XCTAssertEqual(answer.events.count, 1)
        XCTAssertEqual(relays.opened(nos), 2)
    }

    /// The second try gets what is left of the deadline, not a new one.
    func testARetryThatHangsStopsAtTheFirstDeadline() async throws {
        let (one, relays) = link(.init(behavior: .silent, failingConnections: 1, failureDelay: .milliseconds(700)))
        let start = ContinuousClock.now
        let answer = await one.ask([RelayFilter(kinds: [1], limit: 10)], deadline: start + .seconds(1))
        let took = ContinuousClock.now - start
        XCTAssertEqual(answer.outcome, .timedOut)
        XCTAssertEqual(relays.opened(nos), 2)
        XCTAssertGreaterThanOrEqual(took, .seconds(1))
        XCTAssertLessThan(took, .milliseconds(1500), "a new deadline would end at 1.7 s")
    }

    /// Cut off half way: the events are kept, but it isn't an answer.
    func testADroppedConnectionIsNotAnAnswer() async throws {
        let ann = try Person()
        let (one, _) = link(.init(events: [try ann.raw(1, at: 1)], behavior: .dropsAfterEvents))
        let answer = await ask(one)
        XCTAssertEqual(answer.outcome, .failed)
        XCTAssertEqual(answer.events.count, 1)
    }

    func testCancellingAndClosing() async throws {
        let (one, relays) = link(.init(behavior: .silent))
        let cancelled = Task { await ask(one) }
        for _ in 0..<200 where relays.asked.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        cancelled.cancel()
        let first = await cancelled.value
        XCTAssertEqual(first.outcome, .cancelled)

        let closed = Task { await ask(one) }
        for _ in 0..<200 where relays.asked.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        await one.close()
        let second = await closed.value
        XCTAssertEqual(second.outcome, .cancelled)
        XCTAssertTrue(relays.sockets.allSatisfy(\.isClosed))
        XCTAssertEqual(relays.opened(nos), 1, "closing must not reconnect")
    }

    func testAskingWhenAlreadyCancelledReturns() async throws {
        let (one, _) = link(.init())
        let task = Task { () -> RelayAnswer in
            withUnsafeCurrentTask { $0?.cancel() }
            return await ask(one)
        }
        let answer = await task.value
        XCTAssertEqual(answer.outcome, .cancelled)
    }
}
