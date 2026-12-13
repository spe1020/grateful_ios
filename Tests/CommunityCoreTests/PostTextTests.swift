import XCTest
import NostrCore
@testable import CommunityCore

final class PostTextTests: XCTestCase {
    func links(_ text: String) -> [String] {
        PostText.parts(text).compactMap { if case .link(_, let shown) = $0 { shown } else { nil } }
    }

    func testPlainTextStaysPlain() {
        for text in ["", "Grateful for #coffee and **friends**.", "[click](me)", "line one\n\nline two", "www.example.com", "👨‍👩‍👧 שלום مرحبا"] {
            XCTAssertEqual(PostText.parts(text), text.isEmpty ? [] : [.text(text)])
        }
    }

    func testOnlySafeLinksAreLinks() {
        XCTAssertEqual(links("See https://example.com/a?b=1#c, ok"), ["https://example.com/a?b=1#c"])
        for text in ["http://example.com", "lightning:lnbc1", "javascript:alert(1)", "file:///etc/hosts", "tel:123", "nostr:hello",
                     "https://", "https://bank.com@evil.com/x", "https://user:pass@evil.com", #"https://bank.com\@evil.com"#, "https://%65vil.com@x"] {
            XCTAssertEqual(links(text), [], text)
            XCTAssertEqual(PostText.parts(text), [.text(text)], text)
        }
    }

    /// The address shown is the one that opens.
    func testLookalikeHostsShowTheirRealAddress() {
        // The first letter is a Cyrillic а.
        XCTAssertEqual(links("https://\u{430}pple.com/login"), ["https://xn--pple-43d.com/login"])
        XCTAssertEqual(links("https://evil.com/\u{202E}moc.knab"), ["https://evil.com/%E2%80%AEmoc.knab"])
        for case .link(let url, let shown) in PostText.parts("https://example.com/é https://example.com") {
            XCTAssertEqual(url.absoluteString, shown)
        }
    }

    func testDirectionControlsAreRemovedFromText() {
        XCTAssertEqual(PostText.parts("a\u{202E}b\u{2066}c\u{2069}"), [.text("abc")])
        XCTAssertEqual(PostText.parts("\u{202E}"), [])
    }

    func testReferences() throws {
        let ana = try Person()
        let npub = try NostrKeys.npub(XCTUnwrap(NostrKeys.data(hex: ana.pubkey)))
        XCTAssertEqual(PostText.parts("Thanks nostr:\(npub)!"), [.text("Thanks "), .mention(pubkey: ana.pubkey), .text("!")])
        // A damaged address, a bare one, and a secret key are never decoded.
        let nsec = try NostrKeys.nsec(ana.key)
        let damaged = String(npub.dropLast()) + (npub.hasSuffix("q") ? "p" : "q")
        for text in ["nostr:\(damaged)", npub, "nostr:\(nsec)"] { XCTAssertEqual(PostText.parts(text), [.text(text)]) }
        XCTAssertNil(NostrReference(bech32: nsec))
        XCTAssertNil(NostrReference(bech32: "N" + npub.dropFirst()))
        XCTAssertNil(NostrReference(bech32: String(repeating: "q", count: 100_000)))
    }

    func testOnePostCannotAskForHundredsOfLookups() {
        let text = String(repeating: "https://example.com ", count: 200)
        XCTAssertEqual(links(text).count, PostText.maxActive)
        let back = PostText.parts(text).map { part -> String in
            switch part {
            case .text(let t): t
            case .link(_, let shown): shown
            default: ""
            }
        }.joined()
        XCTAssertEqual(back, text, "nothing is lost")
    }

    func testHugeTextIsQuick() {
        for text in [String(repeating: "a", count: 65_000), String(repeating: "e\u{301}", count: 20_000), String(repeating: "https://", count: 8_000),
                     String(repeating: "nostr:npub1", count: 5_000), "https://" + String(repeating: "a", count: 60_000)] {
            let start = Date()
            _ = PostText.parts(text)
            XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        }
    }

    func testNames() throws {
        let ana = try Person()
        let key = DisplayName.shortKey(ana.pubkey)
        XCTAssertTrue(key.hasPrefix("npub1"))
        XCTAssertEqual(key.count, 13)
        func name(_ s: String?) -> String { DisplayName.of(pubkey: ana.pubkey, profileName: s) }
        XCTAssertEqual(name("  Ana \n\t Maria "), "Ana Maria")
        XCTAssertEqual(name("A\u{200B}na\u{202E}\u{2066}\u{FEFF}\u{0}\u{AD}"), "Ana")
        XCTAssertEqual(name("\u{2800}Ana\u{2800}"), "Ana")
        XCTAssertEqual(name("أنا 👋"), "أنا 👋")
        for empty in [nil, "", "   ", "\u{200B}\u{202E}", "\n", "\u{2800}\u{2800}"] { XCTAssertEqual(name(empty), key) }
        XCTAssertLessThanOrEqual(name("a" + String(repeating: "\u{301}", count: 5_000)).unicodeScalars.count, DisplayName.maxLength)
        XCTAssertEqual(DisplayName.shortKey("junk"), "npub…")
    }
}
