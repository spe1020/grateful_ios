import Foundation
import NostrCore

/// S13: finds Nostr secret keys in journal text (spec
/// PLANS/GRATEFUL_DAY_IOS_S13_KEY_PASTE_GUARD_SPEC_2026_12_05.md r2).
///
/// - `nsec1…`, any case: the fixed 63-character window starting at `nsec1`
///   (Audit S1), counted only when it decodes to a valid 32-byte key with a
///   valid checksum. Any account's key.
/// - 64 hex characters, not part of a longer run of hex: counted only when it
///   is the connected account's own key.
///
/// "Own key" is decided by deriving the candidate's public key and comparing
/// it with the connected account's public key, in memory. That gives the
/// same answer as comparing with the Keychain key without reading the
/// Keychain at all, and with no account (`ownerPubkey == nil`) only `nsec`
/// is checked. Nothing here logs, stores or sends the text or a match.
public enum SecretKeyGuard {
    public enum Finding: Equatable, Sendable {
        /// An `nsec` that isn't the connected account's.
        case secretKey
        /// The connected account's own key, as `nsec` or hex.
        case journalKey
    }

    struct Match {
        let range: Range<String.Index>
        let isOwn: Bool
    }

    static let nsecLength = 63
    static let hexLength = 64

    /// What the warning should say for `text`, or nil when it holds no key.
    /// The account's own key wins over any other key.
    public static func finding(in text: String, ownerPubkey: String?) -> Finding? {
        let found = matches(in: text, ownerPubkey: ownerPubkey)
        guard !found.isEmpty else { return nil }
        return found.contains(where: \.isOwn) ? .journalKey : .secretKey
    }

    /// True when `text` holds a key that must not leave the iPhone.
    public static func containsKey(_ text: String, ownerPubkey: String?) -> Bool {
        finding(in: text, ownerPubkey: ownerPubkey) != nil
    }

    /// `text` with every detected key token deleted and every other
    /// character left exactly as it was.
    public static func removingKeys(from text: String, ownerPubkey: String?) -> String {
        var out = text
        // Back to front, so earlier ranges stay valid.
        for match in matches(in: text, ownerPubkey: ownerPubkey).reversed() {
            out.removeSubrange(match.range)
        }
        return out
    }

    // MARK: - Matching

    static func matches(in text: String, ownerPubkey: String?) -> [Match] {
        let owner = ownerPubkey?.lowercased()
        var found = nsecMatches(in: text, owner: owner)
        if let owner { found += hexMatches(in: text, owner: owner) }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        // Drop overlaps (a hex run can't sit inside a bech32 window, but be safe).
        var result: [Match] = []
        for m in found where result.last.map({ $0.range.upperBound <= m.range.lowerBound }) ?? true {
            result.append(m)
        }
        return result
    }

    private static func nsecMatches(in text: String, owner: String?) -> [Match] {
        var result: [Match] = []
        var searchStart = text.startIndex
        while let hit = text.range(of: "nsec1", options: .caseInsensitive, range: searchStart..<text.endIndex) {
            guard let end = text.index(hit.lowerBound, offsetBy: nsecLength, limitedBy: text.endIndex) else { break }
            let window = String(text[hit.lowerBound..<end])
            if let secret = try? NostrKeys.decodeNsec(window), NostrKeys.isValidPrivateKey(secret) {
                result.append(Match(range: hit.lowerBound..<end, isOwn: isOwn(secret, owner: owner)))
                searchStart = end
            } else {
                searchStart = hit.upperBound
            }
        }
        return result
    }

    private static func hexMatches(in text: String, owner: String) -> [Match] {
        var result: [Match] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i].isHexDigit, text[i].isASCII else { i = text.index(after: i); continue }
            var j = i
            var count = 0
            while j < text.endIndex, text[j].isHexDigit, text[j].isASCII { j = text.index(after: j); count += 1 }
            if count == hexLength, let secret = NostrKeys.data(hex: String(text[i..<j])),
               NostrKeys.isValidPrivateKey(secret), isOwn(secret, owner: owner) {
                result.append(Match(range: i..<j, isOwn: true))
            }
            i = j
        }
        return result
    }

    private static func isOwn(_ secret: Data, owner: String?) -> Bool {
        guard let owner, let pubkey = try? NostrKeys.publicKey(for: secret) else { return false }
        return NostrKeys.hex(pubkey) == owner
    }
}
