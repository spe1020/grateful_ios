import Foundation
import NostrCore

/// What one relay said to one request.
struct RelayAnswer: Sendable {
    enum Outcome: Sendable {
        /// It sent everything it has, and all of it could be read.
        case answered
        /// It finished, but at least one message couldn't be read or checked.
        /// What's missing may be what matters, so it counts as no answer.
        case unreadable
        case timedOut, refused, failed, cancelled
    }

    var outcome: Outcome
    /// Everything that arrived and could be checked, whatever the outcome.
    var events: [VerifiedEvent]
    /// A filter returned as many events as it allows, so there may be more.
    var isFull: Bool
}

/// One relay's connection: opens when first asked, carries several requests
/// at once, and reconnects for the next request after it drops.
actor RelayLink {
    private struct Request {
        let filters: [RelayFilter]
        var counts: [Int]
        var events: [VerifiedEvent] = []
        var seen: Set<String> = []
        var isReadable = true
        let reply: CheckedContinuation<RelayAnswer, Never>
        var timer: Task<Void, Never>?
    }

    private static let rest = Duration.seconds(30)

    private let url: URL
    private let connector: any RelayConnector
    private var socket: (any RelaySocket)?
    private var reader: Task<Void, Never>?
    /// Goes up with every connection, so a late failure of an old one can't
    /// end requests on the new one.
    private var connection = 0
    /// Whether this connection has ever sent anything.
    private var hasSpoken = false
    /// Set when a new connection stayed silent for a whole deadline.
    private var restsUntil: ContinuousClock.Instant?
    private var requests: [String: Request] = [:]
    private var lastRequest = 0

    init(url: URL, connector: any RelayConnector) {
        self.url = url
        self.connector = connector
    }

    deinit {
        reader?.cancel()
        socket?.close()
    }

    /// Asks once, and once more if the connection fails: in five days of
    /// checks, damus refused about four connections in ten, and a second try
    /// right away often worked. Both tries share the deadline.
    ///
    /// A relay that hangs would cost every step of a load a full deadline, so
    /// after one it isn't waited for again for a while. It counts as not
    /// having answered, exactly as if it had been.
    func ask(_ filters: [RelayFilter], deadline: ContinuousClock.Instant) async -> RelayAnswer {
        if let restsUntil, restsUntil > .now { return RelayAnswer(outcome: .timedOut, events: [], isFull: false) }
        let first = await askOnce(filters, deadline: deadline)
        guard first.outcome == .failed, !Task.isCancelled else { return first }
        var second = await askOnce(filters, deadline: deadline)
        let known = Set(second.events.map(\.id))
        second.events += first.events.filter { !known.contains($0.id) }
        return second
    }

    /// Waits for the relay again, even if it was silent just now.
    func wake() {
        restsUntil = nil
    }

    /// Ends every request and closes the connection. Asking again reopens it.
    func close() {
        end(.cancelled)
    }

    private func askOnce(_ filters: [RelayFilter], deadline: ContinuousClock.Instant) async -> RelayAnswer {
        lastRequest += 1
        let id = "c\(lastRequest)"
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                requests[id] = Request(filters: filters, counts: filters.map { _ in 0 }, reply: reply)
                requests[id]?.timer = Task { [weak self] in
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    if !Task.isCancelled { await self?.timeOut(id) }
                }
                Task { await self.send(id, filters) }
            }
        } onCancel: {
            Task { await self.finish(id, .cancelled) }
        }
    }

    private func send(_ id: String, _ filters: [RelayFilter]) async {
        guard requests[id] != nil else { return }
        let socket = connected()
        let connection = self.connection
        do {
            try await socket.send(ClientMessage.request(id: id, filters).text())
        } catch {
            lost(connection)
        }
    }

    private func connected() -> any RelaySocket {
        if let socket { return socket }
        let socket = connector.open(url)
        self.socket = socket
        connection += 1
        hasSpoken = false
        reader = Task { [weak self, connection] in
            while let text = try? await socket.receive() {
                guard let self, await self.receive(text, on: connection) else { return }
            }
            await self?.lost(connection)
        }
        return socket
    }

    /// False when the connection has been replaced.
    private func receive(_ text: String, on connection: Int) -> Bool {
        guard connection == self.connection, socket != nil else { return false }
        hasSpoken = true
        switch RelayMessage.read(text) {
        case .event(let id, let event): add(event, to: id)
        case .endOfStored(let id): finish(id, .answered)
        case .closed(let id): finish(id, .refused)
        case .other: break
        case nil:
            // It can't be told which request this belonged to.
            for id in requests.keys { requests[id]?.isReadable = false }
        }
        return true
    }

    private func add(_ event: NostrEvent?, to id: String) {
        guard var request = requests.removeValue(forKey: id) else { return }
        defer { requests[id] = request }
        guard let event, let verified = VerifiedEvent(event) else {
            request.isReadable = false
            return
        }
        // Not what was asked for, or a repeat: no reason to keep it.
        let matching = request.filters.indices.filter { request.filters[$0].matches(verified) }
        guard !matching.isEmpty, request.seen.insert(verified.id).inserted else { return }
        // More than the limits allow. Keeping it all would let a relay fill
        // the memory, so the answer is cut here and doesn't count.
        guard request.events.count < request.filters.reduce(0, { $0 + $1.limit }) else {
            request.isReadable = false
            return
        }
        for i in matching { request.counts[i] += 1 }
        request.events.append(verified)
    }

    private func timeOut(_ id: String) {
        finish(id, .timedOut)
        // Not a word since it opened: start afresh next time.
        if !hasSpoken, requests.isEmpty {
            end(.timedOut)
            restsUntil = .now + Self.rest
        }
    }

    private func lost(_ connection: Int) {
        if connection == self.connection, socket != nil { end(.failed) }
    }

    private func end(_ outcome: RelayAnswer.Outcome) {
        reader?.cancel()
        reader = nil
        socket?.close()
        socket = nil
        for id in requests.keys { finish(id, outcome) }
    }

    private func finish(_ id: String, _ outcome: RelayAnswer.Outcome) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.timer?.cancel()
        let isFull = zip(request.filters, request.counts).contains { $1 >= $0.limit }
        request.reply.resume(returning: RelayAnswer(
            outcome: outcome == .answered && !request.isReadable ? .unreadable : outcome,
            events: request.events, isFull: isFull))
        // A relay that closed the request itself needs no CLOSE.
        if let socket, outcome != .refused {
            Task { try? await socket.send(ClientMessage.close(id: id).text()) }
        }
    }
}
