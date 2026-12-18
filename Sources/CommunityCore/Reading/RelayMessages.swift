import Foundation
import NostrCore

/// What to ask a relay for (NIP-01). Every filter has a limit, so an answer
/// that may have been cut short can be recognised.
struct RelayFilter: Hashable, Sendable, Encodable {
    var kinds: [Int]
    var ids: [String]? = nil
    var authors: [String]? = nil
    /// Tag values by tag letter, such as `["d": ["2026-12-11"]]`.
    var tags: [String: [String]] = [:]
    var until: Int? = nil
    var limit: Int

    /// Whether a relay that follows this filter could send `e`.
    func matches(_ e: VerifiedEvent) -> Bool {
        kinds.contains(e.kind)
            && ids?.contains(e.id) != false
            && authors?.contains(e.author) != false
            && until.map { e.createdAt <= $0 } != false
            && tags.allSatisfy { name, wanted in e.values(name).contains { wanted.contains($0) } }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(kinds, forKey: Key("kinds"))
        try c.encodeIfPresent(ids, forKey: Key("ids"))
        try c.encodeIfPresent(authors, forKey: Key("authors"))
        for (name, values) in tags { try c.encode(values, forKey: Key("#" + name)) }
        try c.encodeIfPresent(until, forKey: Key("until"))
        try c.encode(limit, forKey: Key("limit"))
    }
}

/// The two messages this module sends. There is no case for publishing.
enum ClientMessage: Encodable {
    case request(id: String, [RelayFilter])
    case close(id: String)

    func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        switch self {
        case .request(let id, let filters):
            try c.encode("REQ")
            try c.encode(id)
            for filter in filters { try c.encode(filter) }
        case .close(let id):
            try c.encode("CLOSE")
            try c.encode(id)
        }
    }

    func text() throws -> String {
        String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

/// A message from a relay.
enum RelayMessage: Decodable {
    /// `event` is nil when the message held something that isn't an event.
    case event(id: String, NostrEvent?)
    case endOfStored(id: String)
    case closed(id: String)
    /// NOTICE, AUTH and kinds of message added later. Nothing here needs them.
    case other

    init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        switch try c.decode(String.self) {
        case "EVENT": self = .event(id: try c.decode(String.self), try? c.decode(NostrEvent.self))
        case "EOSE": self = .endOfStored(id: try c.decode(String.self))
        case "CLOSED": self = .closed(id: try c.decode(String.self))
        default: self = .other
        }
    }

    /// Nil when the text isn't a relay message at all.
    static func read(_ text: String) -> RelayMessage? {
        try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
    }
}
