import XCTest
@testable import GratefulDay

/// The license notices inside the built app (Seth, 4073caa9).
final class AcknowledgementsTests: XCTestCase {
    /// Every component's full license, read from the app bundle.
    func testBuiltAppCarriesEveryNotice() throws {
        let text = try XCTUnwrap(Acknowledgements.text(), "THIRD_PARTY_NOTICES.md is in the app bundle")
        let sections = text.components(separatedBy: "\n## ")
        let expected: [(heading: String, lines: [String])] = [
            ("1. Wisp iOS", ["Copyright (c) 2025 Barry Deen", "Permission is hereby granted"]),
            ("2. swift-secp256k1", ["Copyright (c) 2026 Timechain Software Initiative, Inc.", "Permission is hereby granted"]),
            ("3. libsecp256k1", ["Copyright (c) 2013 Pieter Wuille", "Permission is hereby granted"]),
            ("4. SwiftCrypto", ["Copyright 2019 The SwiftCrypto Project", "derivation of various files from SwiftNIO",
                                "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION", "END OF TERMS AND CONDITIONS"]),
        ]
        for (heading, lines) in expected {
            let section = try XCTUnwrap(sections.first { $0.hasPrefix(heading) }, heading)
            for line in lines { XCTAssertTrue(section.contains(line), "\(heading): \(line)") }
        }
    }

    /// The screen drops no license text: the license blocks, joined again,
    /// are every non-blank line inside the file's fences, unchanged.
    func testScreenShowsEveryLicenseLine() throws {
        let text = try XCTUnwrap(Acknowledgements.text())
        let fenced = text.components(separatedBy: "```").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        let expected = fenced.flatMap { $0.components(separatedBy: "\n") }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let shown = Acknowledgements.blocks(text).flatMap { block -> [String] in
            if case .license(let paragraph) = block { paragraph.components(separatedBy: "\n") } else { [] }
        }
        XCTAssertGreaterThan(expected.count, 200)
        XCTAssertEqual(shown, expected)
    }

    func testBlocksAndLinks() {
        let source = "# Title\n\nWords\n- one\n  - two\n\n| A | B |\n|---|---|\n| c | d |\n\n```\n  x\ny\n\nz\n```\n"
        XCTAssertEqual(Acknowledgements.blocks(source), [
            .heading("Title"), .paragraph("Words"), .bullet("one", nested: false), .bullet("two", nested: true),
            .paragraph("A · B"), .paragraph("c · d"), .license("  x\ny"), .license("z"),
        ])
        let text = Acknowledgements.inline("[here](LICENSE) and [web](https://example.com)")
        XCTAssertEqual(String(text.characters), "here and web")
        XCTAssertEqual(text.runs.compactMap(\.link), [URL(string: "https://example.com")])
    }
}
