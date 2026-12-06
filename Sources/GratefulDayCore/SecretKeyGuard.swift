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
    /// Unicode scalar left exactly as it was. A combining mark or variation
    /// selector right after a key stays (Audit L1 on #67).
    public static func removingKeys(from text: String, ownerPubkey: String?) -> String {
        var scalars = text.unicodeScalars
        // Back to front, so earlier ranges stay valid.
        for match in matches(in: text, ownerPubkey: ownerPubkey).reversed() {
            scalars.removeSubrange(match.range)
        }
        return String(scalars)
    }

    // MARK: - Matching

    /// Matching runs over Unicode scalars, not Characters (Audit L1 on #67):
    /// a combining mark (U+0301) or variation selector (U+FE0F) right after a
    /// key joins the key's last character into one grapheme, which would
    /// otherwise push the window off by one and fail the checksum. Ranges
    /// are scalar-aligned indices into `text.unicodeScalars`.
    static func matches(in text: String, ownerPubkey: String?) -> [Match] {
        let owner = ownerPubkey?.lowercased()
        let view = text.unicodeScalars
        let indices = Array(view.indices) + [view.endIndex]
        let scalars = Array(view)
        var found = nsecMatches(scalars, indices, owner: owner)
        if let owner { found += hexMatches(scalars, indices, owner: owner) }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        // Drop overlaps (a hex run can't sit inside a bech32 window, but be safe).
        var result: [Match] = []
        for m in found where result.last.map({ $0.range.upperBound <= m.range.lowerBound }) ?? true {
            result.append(m)
        }
        return result
    }

    private static let prefix = Array("nsec1".unicodeScalars)

    private static func isPrefix(_ scalars: [Unicode.Scalar], at i: Int) -> Bool {
        guard i + prefix.count <= scalars.count else { return false }
        for k in 0..<prefix.count {
            let c = scalars[i + k].properties.lowercaseMapping
            guard c == String(prefix[k]) else { return false }
        }
        return true
    }

    private static func nsecMatches(_ scalars: [Unicode.Scalar], _ indices: [String.Index], owner: String?) -> [Match] {
        var result: [Match] = []
        var i = 0
        while i + nsecLength <= scalars.count {
            guard isPrefix(scalars, at: i) else { i += 1; continue }
            var window = String.UnicodeScalarView()
            window.append(contentsOf: scalars[i..<(i + nsecLength)])
            if let secret = try? NostrKeys.decodeNsec(String(window)), NostrKeys.isValidPrivateKey(secret) {
                result.append(Match(range: indices[i]..<indices[i + nsecLength], isOwn: isOwn(secret, owner: owner)))
                i += nsecLength
            } else {
                i += prefix.count
            }
        }
        return result
    }

    private static func isHex(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x30...0x39, 0x41...0x46, 0x61...0x66: true
        default: false
        }
    }

    private static func hexMatches(_ scalars: [Unicode.Scalar], _ indices: [String.Index], owner: String) -> [Match] {
        var result: [Match] = []
        var i = 0
        while i < scalars.count {
            guard isHex(scalars[i]) else { i += 1; continue }
            var j = i
            while j < scalars.count, isHex(scalars[j]) { j += 1 }
            if j - i == hexLength {
                var run = String.UnicodeScalarView()
                run.append(contentsOf: scalars[i..<j])
                if let secret = NostrKeys.data(hex: String(run)), NostrKeys.isValidPrivateKey(secret),
                   isOwn(secret, owner: owner) {
                    result.append(Match(range: indices[i]..<indices[j], isOwn: true))
                }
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
