import Foundation
import NostrCore

/// Sends one signed kind 1 to relays and says, per relay, whether it can
/// have been stored (spec r2 §5, Audit F1/F4).
///
/// Unlike `RelayPublisher` (the journal's), it tells "never sent" apart from
/// "sent, no answer": only the first lets the app say "Nothing was posted".
/// It never signs: a retry passes the stored event, so it's the same id.
struct ShareSender: Sendable {
    enum RelayResult: Equatable, Sendable {
        /// `["OK", id, true, …]`, including `duplicate:`: the relay holds it.
        case accepted
        /// `["OK", id, false, …]`: not stored.
        case rejected
        /// The frame never left: no connection, or the send failed.
        case notSent
        /// Sent, then no OK for this id before the timeout or a close. The
        /// relay may have stored it.
        case noAnswer
    }

    var transport: RelayTransport
    var timeout: Duration = .seconds(8)

    func send(_ event: NostrEvent, to relays: [URL]) async -> [URL: RelayResult] {
        guard let data = try? JSONEncoder().encode(event) else {
            return Dictionary(uniqueKeysWithValues: relays.map { ($0, .notSent) })
        }
        let frame = "[\"EVENT\"," + String(decoding: data, as: UTF8.self) + "]"
        return await withTaskGroup(of: (URL, RelayResult).self) { group in
            for url in Set(relays) {
                group.addTask { (url, await send(frame: frame, eventId: event.id, to: url)) }
            }
            var out: [URL: RelayResult] = [:]
            for await (url, result) in group { out[url] = result }
            return out
        }
    }

    /// Whether the send was started, set from the sending task.
    private final class SentFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    private func send(frame: String, eventId: String, to url: URL) async -> RelayResult {
        if Task.isCancelled { return .notSent }
        let connection: RelayConnection
        do { connection = try await transport.connect(url) } catch { return .notSent }
        defer { connection.close() }
        let sent = SentFlag()
        let timeout = self.timeout
        let answer: RelayResult? = await withTaskCancellationHandler {
            await withTaskGroup(of: RelayResult?.self) { group in
                group.addTask {
                    // Inside the timeout: a socket that never opens holds the
                    // first send (as in `RelayPublisher`).
                    // Audit F3: once the send has started the frame may be
                    // out, even if the call hasn't returned by the timeout.
                    // Only a send that failed is "not sent".
                    sent.set()
                    do { try await connection.send(frame) } catch { return .notSent }
                    while true {
                        guard let text = try? await connection.receive() else { return nil }
                        // Only an OK for this id counts.
                        if case .ok(let id, let accepted, _) = RelayMessage.parse(text), id == eventId {
                            return accepted ? .accepted : .rejected
                        }
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: timeout)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                connection.close()
                return first
            }
        } onCancel: {
            connection.close()
        }
        if let answer { return answer }
        return sent.isSet ? .noAnswer : .notSent
    }
}

/// What a share attempt amounts to (spec r2 §5).
enum ShareOutcome: Equatable, Sendable {
    /// At least one relay answered OK true.
    case shared(relayCount: Int)
    /// Nothing was sent, or every relay answered OK false: nothing is stored.
    case notPosted
    /// No OK true, but it may have been stored somewhere.
    case unconfirmed

    /// At least one OK true is "shared"; only "never sent" and "OK false"
    /// make "Nothing was posted" true (Audit F1). No relays at all is nothing sent.
    static func classify(_ results: [URL: ShareSender.RelayResult]) -> ShareOutcome {
        let accepted = results.values.filter { $0 == .accepted }.count
        if accepted > 0 { return .shared(relayCount: accepted) }
        if results.values.allSatisfy({ $0 == .rejected || $0 == .notSent }) { return .notPosted }
        return .unconfirmed
    }
}
