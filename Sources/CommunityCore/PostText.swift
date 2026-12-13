import Foundation
import NostrCore

/// A post's text split into the parts a card draws. Everything that isn't
/// listed here stays plain text: no Markdown, no hashtag links, and no scheme
/// but `https` (Audit U3, U4).
public enum PostText {
    public enum Part: Equatable, Sendable {
        case text(String)
        /// `shown` is the address the link really opens, never other words.
        case link(URL, shown: String)
        case mention(pubkey: String)
        /// A quoted post. Cards inside a quote draw `written` instead, so
        /// quotes never nest.
        case quote(NostrReference, written: String)
    }

    /// Links, mentions and quotes past this many in one post stay plain
    /// text, so one post can't ask the app for hundreds of lookups.
    static let maxActive = 20

    /// The website's pattern (`NoteContent.tsx` at b3489d1) without hashtags.
    private static let pattern = try! NSRegularExpression(pattern:
        #"(https?://[^\s]+)|nostr:((?:npub1|note1|nprofile1|nevent1|naddr1)[023456789acdefghjklmnpqrstuvwxyz]{20,})\b"#)

    public static func parts(_ content: String) -> [Part] {
        var parts: [Part] = []
        var plain = ""
        var active = 0
        func flush() {
            let text = withoutDirectionControls(plain)
            if !text.isEmpty { parts.append(.text(text)) }
            plain = ""
        }
        var position = content.startIndex
        for match in pattern.matches(in: content, range: NSRange(content.startIndex..., in: content)) {
            if active == maxActive { break }
            guard let whole = Range(match.range, in: content), whole.lowerBound >= position else { continue }
            let written = String(content[whole])
            var part: Part?
            var rest = ""
            if match.range(at: 1).location != NSNotFound {
                let (address, trailing) = splitTrailingPunctuation(written)
                part = link(address)
                rest = trailing
            } else if let range = Range(match.range(at: 2), in: content),
                      let reference = NostrReference(bech32: String(content[range])) {
                if case .profile(let pubkey) = reference { part = .mention(pubkey: pubkey) }
                else { part = .quote(reference, written: written) }
            }
            guard let part else { continue }
            plain += content[position..<whole.lowerBound]
            flush()
            parts.append(part)
            active += 1
            plain = rest
            position = whole.upperBound
        }
        plain += content[position...]
        flush()
        return parts
    }

    /// `https` with a real host and no user name in front of it, because
    /// `https://bank.com@evil.com` opens evil.com. `shown` is the encoded
    /// address, so lookalike letters in the host appear as `xn--…`.
    private static func link(_ address: String) -> Part? {
        guard let url = URL(string: address), let parts = URLComponents(string: address),
              parts.scheme?.lowercased() == "https", parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil,
              let host = parts.encodedHost, !host.isEmpty, !host.contains("%"),
              // What is shown must be what opens, host included.
              url.absoluteString.utf8.allSatisfy({ $0 < 0x80 }), url.absoluteString.dropFirst("https://".count).hasPrefix(host)
        else { return nil }
        return .link(url, shown: url.absoluteString)
    }

    /// The website's `splitTrailingPunctuation`.
    static func splitTrailingPunctuation(_ raw: String) -> (url: String, trailing: String) {
        let end = raw.unicodeScalars.lastIndex { !".,;:!?".unicodeScalars.contains($0) }
        guard let end else { return ("", raw) }
        let cut = raw.unicodeScalars.index(after: end)
        return (String(raw.unicodeScalars[..<cut]), String(raw.unicodeScalars[cut...]))
    }

    /// Removes the characters that force text to run the other way, which
    /// could flip the address beside them. Right-to-left languages don't need
    /// them, and their own letters are untouched.
    static func withoutDirectionControls(_ text: String) -> String {
        var scalars = text.unicodeScalars
        scalars.removeAll { (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) }
        return String(scalars)
    }
}

/// The name shown for a person.
public enum DisplayName {
    /// Longest name kept, in Unicode scalars, so stacked accents count too.
    static let maxLength = 60

    /// The profile's name without invisible or direction-changing characters
    /// and on one line, or a short `npub` when nothing is left (Audit U3).
    public static func of(pubkey: String, profileName: String?) -> String {
        clean(profileName ?? "") ?? shortKey(pubkey)
    }

    static func clean(_ name: String) -> String? {
        var out = String.UnicodeScalarView()
        for s in name.unicodeScalars {
            if s.properties.isWhitespace {
                if let last = out.last, last != " " { out.append(" ") }
            } else if !s.properties.isDefaultIgnorableCodePoint, s.properties.generalCategory != .control,
                      s.properties.generalCategory != .format {
                out.append(s)
            }
            if out.count == maxLength { break }
        }
        let result = String(out).trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }

    /// `npub1abc…wxyz`.
    public static func shortKey(_ pubkey: String) -> String {
        guard HexID.isValid(pubkey), let data = NostrKeys.data(hex: pubkey), let npub = try? NostrKeys.npub(data) else { return "npub…" }
        return "\(npub.prefix(8))…\(npub.suffix(4))"
    }
}
