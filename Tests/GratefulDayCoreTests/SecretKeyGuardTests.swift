import XCTest
import NostrCore
@testable import GratefulDayCore

/// S13 acceptance criteria 1–3, 4a, 6 and 9 for the detector. Every key is a
/// throwaway generated here; none is written to a fixture or printed.
final class SecretKeyGuardTests: XCTestCase {
    private var mine = Data()
    private var minePub = ""
    private var other = Data()

    override func setUpWithError() throws {
        mine = try NostrKeys.generatePrivateKey()
        minePub = NostrKeys.hex(try NostrKeys.publicKey(for: mine))
        other = try NostrKeys.generatePrivateKey()
    }

    private func nsec(_ key: Data) throws -> String { try NostrKeys.nsec(key) }

    // MARK: 1. nsec, any account

    func testAnyValidNsecIsFoundWhereverItSits() throws {
        let key = try nsec(other)
        let texts = [
            key,
            key.uppercased(),
            "Grateful for coffee \(key) and sunshine",
            "nostr:\(key)",
            "see https://example.com/p?k=\(key)&x=1",
            "line one\n\(key)\nline three",
        ]
        for text in texts {
            XCTAssertEqual(SecretKeyGuard.finding(in: text, ownerPubkey: minePub), .secretKey)
            XCTAssertEqual(SecretKeyGuard.finding(in: text, ownerPubkey: nil), .secretKey, "no account")
        }
    }

    func testOwnNsecIsTheJournalKey() throws {
        XCTAssertEqual(SecretKeyGuard.finding(in: "x \(try nsec(mine)) y", ownerPubkey: minePub), .journalKey)
        XCTAssertEqual(SecretKeyGuard.finding(in: try nsec(mine).uppercased(), ownerPubkey: minePub.uppercased()),
                       .journalKey)
        // Own key wins when both are present.
        XCTAssertEqual(SecretKeyGuard.finding(in: "\(try nsec(other)) \(try nsec(mine))", ownerPubkey: minePub),
                       .journalKey)
    }

    // MARK: 2. bad checksum, mixed case, short

    func testInvalidNsecStringsAreIgnored() throws {
        let key = try nsec(other)
        var chars = Array(key)
        let last = chars.count - 1
        chars[last] = chars[last] == "q" ? "p" : "q"
        XCTAssertNil(SecretKeyGuard.finding(in: String(chars), ownerPubkey: minePub), "bad checksum")
        XCTAssertNil(SecretKeyGuard.finding(in: String(key.dropLast()), ownerPubkey: minePub), "too short")
        let mixed = "NSEC1" + key.dropFirst(5)
        XCTAssertNil(SecretKeyGuard.finding(in: String(mixed), ownerPubkey: minePub), "mixed case isn't bech32")
        XCTAssertNil(SecretKeyGuard.finding(in: "my nsec1 is safe, nsec1abc", ownerPubkey: minePub))
    }

    // MARK: 4a. run straight into more characters

    func testNsecFollowedByMoreCharactersIsStillFound() throws {
        let key = try nsec(other)
        XCTAssertEqual(SecretKeyGuard.finding(in: key + "abc123", ownerPubkey: nil), .secretKey)
        XCTAssertEqual(SecretKeyGuard.finding(in: "abc" + key + "qqq", ownerPubkey: nil), .secretKey)
    }

    // MARK: Audit L1 on #67: a mark right after the key

    /// A combining acute (U+0301) or a variation selector (U+FE0F) right
    /// after a key joins its last character into one grapheme. Matching is
    /// by Unicode scalar, so the key is still found, and Remove it deletes
    /// exactly the key's scalars: the mark stays.
    func testKeyFollowedByACombiningMarkOrVariationSelectorIsFound() throws {
        let key = try nsec(other)
        let hex = NostrKeys.hex(mine)
        for mark in ["\u{0301}", "\u{FE0F}"] {
            let a = "before \(key)\(mark) after"
            XCTAssertEqual(SecretKeyGuard.finding(in: a, ownerPubkey: minePub), .secretKey)
            XCTAssertEqual(SecretKeyGuard.finding(in: key.uppercased() + mark, ownerPubkey: nil), .secretKey)
            // Compared without printing: a failure message must never hold a key.
            XCTAssertTrue(Array(SecretKeyGuard.removingKeys(from: a, ownerPubkey: minePub).unicodeScalars)
                          == Array("before \(mark) after".unicodeScalars), "only the key's scalars are removed")

            let b = "key \(hex)\(mark)."
            XCTAssertEqual(SecretKeyGuard.finding(in: b, ownerPubkey: minePub), .journalKey)
            XCTAssertTrue(Array(SecretKeyGuard.removingKeys(from: b, ownerPubkey: minePub).unicodeScalars)
                          == Array("key \(mark).".unicodeScalars), "only the hex key's scalars are removed")

            // A mark before the key, or on the first character, doesn't hide it either.
            XCTAssertEqual(SecretKeyGuard.finding(in: "é\(mark)\(key)", ownerPubkey: nil), .secretKey)
        }
    }

    // MARK: 3. hex counts only as the account's own key

    func testOwnHexKeyIsTheJournalKeyInEitherCase() {
        let hex = NostrKeys.hex(mine)
        XCTAssertEqual(SecretKeyGuard.finding(in: hex, ownerPubkey: minePub), .journalKey)
        XCTAssertEqual(SecretKeyGuard.finding(in: hex.uppercased(), ownerPubkey: minePub), .journalKey)
        XCTAssertEqual(SecretKeyGuard.finding(in: "key: \(hex).", ownerPubkey: minePub), .journalKey)
    }

    func testOtherHexIsIgnored() throws {
        let otherHex = NostrKeys.hex(other)
        let otherPub = NostrKeys.hex(try NostrKeys.publicKey(for: other))
        let ownHex = NostrKeys.hex(mine)
        let texts = [
            otherHex,                                   // another account's valid key
            minePub,                                    // this account's own public key
            otherPub,                                   // a hex pubkey
            try NostrKeys.npub(try NostrKeys.publicKey(for: mine)),
            String(repeating: "ab", count: 32),         // an id-like hex value
            "https://example.com/e/\(otherHex)",        // hex inside a URL
            ownHex + otherHex,                          // 128 hex, own key inside a longer run
            "a" + ownHex,                               // 65 hex
            "Grateful for a quiet morning.",
        ]
        for text in texts {
            XCTAssertNil(SecretKeyGuard.finding(in: text, ownerPubkey: minePub))
        }
    }

    // MARK: 9. no account

    func testWithoutAnAccountOnlyNsecIsChecked() throws {
        XCTAssertNil(SecretKeyGuard.finding(in: NostrKeys.hex(mine), ownerPubkey: nil))
        XCTAssertEqual(SecretKeyGuard.finding(in: try nsec(mine), ownerPubkey: nil), .secretKey)
        XCTAssertNil(SecretKeyGuard.finding(in: "", ownerPubkey: nil))
    }

    // MARK: 6. Remove it

    func testRemoveDeletesOnlyTheKeyTokens() throws {
        let a = try nsec(other), b = try nsec(mine), hex = NostrKeys.hex(mine)
        let text = "Café ☕️ — \(a)!\nnostr:\(b)xyz\n\(hex) end  "
        let cleaned = SecretKeyGuard.removingKeys(from: text, ownerPubkey: minePub)
        XCTAssertTrue(cleaned == "Café ☕️ — !\nnostr:xyz\n end  ", "only the keys are removed")
        XCTAssertNil(SecretKeyGuard.finding(in: cleaned, ownerPubkey: minePub))
        // Without an account, the hex stays (it isn't detected).
        XCTAssertTrue(SecretKeyGuard.removingKeys(from: text, ownerPubkey: nil) == "Café ☕️ — !\nnostr:xyz\n\(hex) end  ",
                      "without an account the hex stays")
        XCTAssertEqual(SecretKeyGuard.removingKeys(from: "no keys here", ownerPubkey: minePub), "no keys here")
    }
}
