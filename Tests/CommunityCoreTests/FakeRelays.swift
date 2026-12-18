import Foundation
import NostrCore
@testable import CommunityCore

/// Scripted relays, one per address. They answer filters the way real relays
/// do: newest first, up to the limit (or the relay's own, smaller one).
final class FakeRelays: RelayConnector, @unchecked Sendable {
    enum Behavior { case answers, silent, refuses, dropsAfterEvents }

    struct Relay {
        var events: [NostrEvent] = []
        var behavior = Behavior.answers
        /// Connections that fail before the relay starts working.
        var failingConnections = 0
        /// How long those take to fail.
        var failureDelay = Duration.zero
        /// The most events this relay returns per filter, whatever is asked.
        var cap = Int.max
        /// Sent before the events of every answer.
        var extraMessages: [String] = []
        /// Sends everything it has, whatever was asked for.
        var ignoresFilters = false
    }

    struct Asked { let relay: String; let filters: [[String: Any]] }

    private let lock = NSLock()
    private var relays: [String: Relay]
    private var _asked: [Asked] = []
    private var _opened: [String: Int] = [:]
    private var _sockets: [FakeSocket] = []

    init(_ relays: [String: Relay]) { self.relays = relays }

    var asked: [Asked] { lock.withLock { _asked } }
    var sockets: [FakeSocket] { lock.withLock { _sockets } }
    func opened(_ relay: String) -> Int { lock.withLock { _opened[relay] ?? 0 } }
    func change(_ relay: String, _ body: (inout Relay) -> Void) { lock.withLock { body(&relays[relay]!) } }

    func open(_ url: URL) -> any RelaySocket {
        lock.withLock {
            let name = url.absoluteString
            _opened[name, default: 0] += 1
            let socket = FakeSocket { [weak self] in self?.reply(from: name, to: $0) ?? nil }
            if relays[name] == nil { socket.close() }
            if let failing = relays[name]?.failingConnections, failing > 0 {
                relays[name]?.failingConnections -= 1
                if let delay = relays[name]?.failureDelay, delay > .zero {
                    Task { try? await Task.sleep(for: delay); socket.close() }
                } else {
                    socket.close()
                }
            }
            _sockets.append(socket)
            return socket
        }
    }

    /// The messages to send back, or nil to drop the connection after them.
    private func reply(from name: String, to text: String) -> (messages: [String], drops: Bool)? {
        let message = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [Any]
        guard message[0] as? String == "REQ" else { return ([], false) }
        let id = message[1] as! String, filters = message.dropFirst(2).map { $0 as! [String: Any] }
        return lock.withLock {
            _asked.append(Asked(relay: name, filters: filters))
            guard let relay = relays[name] else { return nil }
            switch relay.behavior {
            case .silent: return ([], false)
            case .refuses: return ([#"["CLOSED","\#(id)","auth-required: sign in"]"#], false)
            case .answers, .dropsAfterEvents: break
            }
            var found: [NostrEvent] = []
            for filter in filters {
                let matching = relay.events.filter { relay.ignoresFilters || Self.matches($0, filter) }
                    .sorted { ($1.createdAt, $0.id) < ($0.createdAt, $1.id) }
                found += matching.prefix(min(filter["limit"] as! Int, relay.cap))
            }
            let events = found.map { #"["EVENT","\#(id)",\#(String(decoding: try! JSONEncoder().encode($0), as: UTF8.self))]"# }
            let extra = relay.extraMessages.map { $0.replacingOccurrences(of: "ID", with: id) }
            let drops = relay.behavior == .dropsAfterEvents
            return (extra + events + (drops ? [] : [#"["EOSE","\#(id)"]"#]), drops)
        }
    }

    private static func matches(_ e: NostrEvent, _ filter: [String: Any]) -> Bool {
        for (key, value) in filter {
            switch key {
            case "kinds": if !(value as! [Int]).contains(e.kind) { return false }
            case "ids": if !(value as! [String]).contains(e.id) { return false }
            case "authors": if !(value as! [String]).contains(e.pubkey) { return false }
            case "until": if e.createdAt > value as! Int { return false }
            case "limit": break
            default:
                let wanted = value as! [String], name = String(key.dropFirst())
                if !e.tags.contains(where: { $0.count > 1 && $0[0] == name && wanted.contains($0[1]) }) { return false }
            }
        }
        return true
    }
}

/// Like `URLSessionWebSocketTask`: once closed, it stays closed.
final class FakeSocket: RelaySocket, @unchecked Sendable {
    struct Closed: Error {}

    private let lock = NSLock()
    private let reply: @Sendable (String) -> (messages: [String], drops: Bool)?
    private var inbox: [String] = []
    private var waiting: [CheckedContinuation<String, any Error>] = []
    private var dropsWhenEmpty = false
    private var _isClosed = false
    private var _sent: [String] = []

    init(reply: @escaping @Sendable (String) -> (messages: [String], drops: Bool)?) { self.reply = reply }

    var isClosed: Bool { lock.withLock { _isClosed } }
    var sent: [String] { lock.withLock { _sent } }

    func send(_ text: String) async throws {
        try lock.withLock {
            if _isClosed { throw Closed() }
            _sent.append(text)
        }
        guard let answer = reply(text) else { return close() }
        lock.withLock {
            inbox += answer.messages
            dropsWhenEmpty = dropsWhenEmpty || answer.drops
        }
        deliver()
    }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { c in
            lock.withLock { waiting.append(c) }
            deliver()
        }
    }

    func close() {
        lock.withLock { _isClosed = true; inbox = [] }
        deliver()
    }

    private func deliver() {
        lock.withLock {
            while !waiting.isEmpty {
                if !inbox.isEmpty {
                    waiting.removeFirst().resume(returning: inbox.removeFirst())
                } else if _isClosed || dropsWhenEmpty {
                    _isClosed = true
                    waiting.removeFirst().resume(throwing: Closed())
                } else {
                    return
                }
            }
        }
    }
}
