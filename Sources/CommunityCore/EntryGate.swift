import Foundation
import NostrCore

/// One person's journal entry for one day.
public struct EntryAddress: Hashable, Sendable {
    public static let kind = 36669

    public let author: String
    /// The `d` tag exactly as signed. Not checked here: a version with an odd
    /// date is still a version.
    public let day: String

    public init(author: String, day: String) {
        self.author = author
        self.day = day
    }

    /// The address a journal entry belongs to; nil for other kinds and for
    /// entries with no `d` tag.
    public init?(of e: VerifiedEvent) {
        guard e.kind == Self.kind, let day = e.event.tagValue("d") else { return nil }
        self.init(author: e.author, day: day)
    }

    /// As written in `a` and `A` tags.
    public var coordinate: String { "\(Self.kind):\(author):\(day)" }
}

/// Which relays must have answered a lookup before an entry may show
/// (Audit P4, plan C11).
///
/// The iPhone saves a journal day to these three relays and calls it saved
/// once two accept it, so any two that answer include one that took the
/// private version. Others may be asked, and what they return counts, but
/// their answer doesn't count toward the two. Changing this list, or the
/// app's `RelaySet.defaultWrite`, needs Audit to recheck the rule.
public struct LookupQuorum: Sendable {
    public let counted: Set<String>
    public let required: Int

    public static let community = LookupQuorum(
        counted: ["wss://relay.damus.io", "wss://nos.lol", "wss://relay.primal.net"], required: 2)

    /// Internal so the app can only use `community`.
    init(counted: Set<String>, required: Int) {
        self.counted = counted
        self.required = required
    }

    func isMet(by answered: Set<String>) -> Bool {
        counted.intersection(answered).count >= required
    }
}

/// Everything the relays returned for one person and day, asked for by author
/// and day with no date limit, plus the author's deletions.
public struct EntryLookup: Sendable {
    public var address: EntryAddress
    /// All versions received, private ones included, in any order. Events
    /// that aren't versions of this entry are ignored.
    public var versions: [VerifiedEvent]
    public var deletions: Deletions
    /// The relays that finished answering, as their `wss://` addresses. A
    /// relay whose answer was cut short, or held something that couldn't be
    /// read, didn't finish.
    public var answered: Set<String>

    public init(address: EntryAddress, versions: [VerifiedEvent], deletions: Deletions, answered: Set<String>) {
        self.address = address
        self.versions = versions
        self.deletions = deletions
        self.answered = answered
    }
}

/// The one way a journal entry becomes a `PublicPost`: newest version first,
/// then decide. Feed, threads, quotes and profiles all use it.
public enum EntryGate {
    public enum Decision: Equatable, Sendable {
        case show(PublicPost)
        /// The newest version is private or deleted. Nothing about it may be
        /// shown, counted or hinted at.
        case hidden
        /// It can't be decided safely. The screen may say some posts are missing.
        case heldBack(Reason)
    }

    public enum Reason: Equatable, Sendable {
        case tooFewRelaysAnswered
        case noVersionFound
        case tooLarge
        case datedAhead
        case malformed
        case looksEncrypted
    }

    public static func decide(_ lookup: EntryLookup, now: Int, limits: DisplayLimits = DisplayLimits(),
                              quorum: LookupQuorum = .community) -> Decision {
        // 1. The newest of everything the author signed, before any limit.
        let newest = newestVersion(of: lookup.address, in: lookup.versions)
        // 2. Private and deleted are certain whoever answered, since another
        // relay could only add a still newer version.
        if let newest, isMarkedPrivate(newest) || lookup.deletions.removes(newest) { return .hidden }
        guard quorum.isMet(by: lookup.answered) else { return .heldBack(.tooFewRelaysAnswered) }
        guard let newest else { return .heldBack(.noVersionFound) }
        // 3. Limits. An older version never takes the newest one's place.
        if limits.isOversized(newest) { return .heldBack(.tooLarge) }
        if limits.isDatedAhead(newest, now: now) { return .heldBack(.datedAhead) }
        if TextChecks.looksEncrypted(newest.event.content) { return .heldBack(.looksEncrypted) }
        guard isWellFormed(newest) else { return .heldBack(.malformed) }
        return .show(PublicPost(newest, source: .journalEntry(day: lookup.address.day)))
    }

    /// Latest `created_at`; ties go to the lowest event ID (NIP-01).
    public static func newestVersion(of address: EntryAddress, in events: some Sequence<VerifiedEvent>) -> VerifiedEvent? {
        events.filter { EntryAddress(of: $0) == address }
            .min { ($1.createdAt, $0.id) < ($0.createdAt, $1.id) }
    }

    /// Any `encrypted` tag, whatever its value, even with none (Audit P2).
    /// Stricter than the journal's own `DailyEntry.isPrivate` on purpose.
    static func isMarkedPrivate(_ e: VerifiedEvent) -> Bool {
        e.event.tags.contains { $0.first?.lowercased() == "encrypted" }
    }

    static func isWellFormed(_ e: VerifiedEvent) -> Bool {
        guard let d = e.event.tagValue("d"), isRealDate(d),
              let day = e.event.tagValue("day").flatMap({ Int($0) }), (1...366).contains(day),
              let published = e.event.tagValue("published_at").flatMap({ Int($0) }), published > 0
        else { return false }
        return TextChecks.isVisible(e.event.content)
    }

    /// `YYYY-MM-DD` that is a real Gregorian date.
    static func isRealDate(_ value: String) -> Bool {
        let b = Array(value.utf8)
        guard b.count == 10, b[4] == 0x2D, b[7] == 0x2D else { return false }
        func number(_ range: Range<Int>) -> Int? {
            var n = 0
            for c in b[range] {
                guard (0x30...0x39).contains(c) else { return nil }
                n = n * 10 + Int(c - 0x30)
            }
            return n
        }
        guard let y = number(0..<4), let m = number(5..<7), let d = number(8..<10), y > 0, (1...12).contains(m) else { return false }
        let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...days[m - 1]).contains(d)
    }
}

/// Checks on a post's text that don't depend on its kind.
enum TextChecks {
    /// False for text that would draw as nothing: spaces, line breaks,
    /// control characters and invisible characters.
    static func isVisible(_ text: String) -> Bool {
        text.unicodeScalars.contains { !isSpace($0) && !isInvisible($0) }
    }

    /// Spaces and line breaks, and blank braille (U+2800), which Unicode
    /// counts as a symbol but draws as nothing.
    static func isSpace(_ s: Unicode.Scalar) -> Bool {
        s.properties.isWhitespace || s.value == 0x2800
    }

    static func isInvisible(_ s: Unicode.Scalar) -> Bool {
        s.properties.isDefaultIgnorableCodePoint || s.properties.generalCategory == .control
    }

    /// The shortest NIP-44 payload is 132 characters.
    private static let shortestPayload = 132

    /// One unbroken run of base64, as NIP-44 writes it, or NIP-04's
    /// `<base64>?iv=<base64>`. Nobody's reflection looks like that.
    static func looksEncrypted(_ content: String) -> Bool {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBase64: (Substring) -> Bool = {
            !$0.isEmpty && $0.utf8.allSatisfy { c in
                (0x30...0x39).contains(c) || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c)
                    || c == 0x2B || c == 0x2F || c == 0x3D || c == 0x2D || c == 0x5F
            }
        }
        if let iv = text.range(of: "?iv=") {
            return isBase64(text[..<iv.lowerBound]) && isBase64(text[iv.upperBound...])
        }
        return text.utf8.count >= shortestPayload && isBase64(text[...])
    }
}
