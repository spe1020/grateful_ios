import Foundation

/// One open connection to a relay. Tests script it.
protocol RelaySocket: Sendable {
    func send(_ text: String) async throws
    /// The next message. Throws once the connection has closed, for good.
    func receive() async throws -> String
    func close()
}

protocol RelayConnector: Sendable {
    /// Starts connecting. A connection that fails throws from `send` or `receive`.
    func open(_ url: URL) -> any RelaySocket
}

/// The only code in this module that uses the network
/// (`scripts/check_community_core.py` refuses it in any other file).
///
/// Community has connections of its own, never the journal sync's. Nothing is
/// stored: no cookies, no cache, no saved passwords.
struct SystemConnector: RelayConnector {
    /// A longer message closes the connection, so that relay counts as not
    /// having answered.
    static let maxMessageBytes = 1_048_576

    private let session = URLSession(configuration: .ephemeral)

    func open(_ url: URL) -> any RelaySocket {
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = Self.maxMessageBytes
        task.resume()
        return SystemSocket(task: task)
    }
}

private struct SystemSocket: RelaySocket {
    let task: URLSessionWebSocketTask

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receive() async throws -> String {
        // Relays send text. Anything else reads as a message that isn't JSON.
        if case .string(let text) = try await task.receive() { return text }
        return ""
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}
