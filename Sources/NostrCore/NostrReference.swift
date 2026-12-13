import Foundation

/// What a NIP-19 address such as `npub1…` or `nevent1…` points at.
///
/// Relay addresses inside `nprofile`, `nevent` and `naddr` are dropped on
/// purpose: the app never connects to a server named inside a post (Audit U8).
/// `nsec` is never decoded here.
public enum NostrReference: Hashable, Sendable {
    case profile(pubkey: String)
    case event(id: String)
    case address(kind: Int, pubkey: String, identifier: String)

    /// Longer than any real address; stops a huge string costing work.
    static let maxLength = 2_000

    public init?(bech32 value: String) {
        guard value.utf8.count <= Self.maxLength,
              value == value.lowercased() || value == value.uppercased(),
              let (hrp, data) = Bech32.decode(value)
        else { return nil }
        switch hrp {
        case "npub":
            guard data.count == 32 else { return nil }
            self = .profile(pubkey: Hex.encode(data))
        case "note":
            guard data.count == 32 else { return nil }
            self = .event(id: Hex.encode(data))
        case "nprofile":
            guard let key = Self.fields(data)?[0], key.count == 32 else { return nil }
            self = .profile(pubkey: Hex.encode(key))
        case "nevent":
            guard let id = Self.fields(data)?[0], id.count == 32 else { return nil }
            self = .event(id: Hex.encode(id))
        case "naddr":
            guard let fields = Self.fields(data),
                  let name = fields[0], let identifier = String(data: name, encoding: .utf8),
                  let author = fields[2], author.count == 32,
                  let kind = fields[3], kind.count == 4
            else { return nil }
            self = .address(kind: kind.reduce(0) { $0 << 8 | Int($1) }, pubkey: Hex.encode(author), identifier: identifier)
        default:
            return nil
        }
    }

    /// NIP-19's type, length, value list: the first value of each type. Nil
    /// when a length runs past the end.
    private static func fields(_ data: Data) -> [UInt8: Data]? {
        let bytes = [UInt8](data)
        var out: [UInt8: Data] = [:]
        var i = 0
        while i < bytes.count {
            guard i + 1 < bytes.count else { return nil }
            let end = i + 2 + Int(bytes[i + 1])
            guard end <= bytes.count else { return nil }
            if out[bytes[i]] == nil { out[bytes[i]] = Data(bytes[(i + 2)..<end]) }
            i = end
        }
        return out
    }
}
