import XCTest
import CryptoKit
import SwiftUI
import GratefulDayCore
@testable import GratefulDay

/// Today card (Prep spec 2026-11-23): affirmation selection, page memory and
/// what ships in the bundle.
@MainActor
final class TodayCardTests: XCTestCase {
    /// The card corrects itself only when it rests exactly on another page,
    /// never during a swipe or an animation.
    @MainActor
    func testWhenTheCardRestsOnAnotherPage() {
        let positions = TodayCardPositions()
        XCTAssertFalse(positions.restsOnAnotherPage(than: "wisdom"), "not laid out yet")
        for (minX, expected) in [(0, false), (0.4, false), (370, true), (-370, true), (740, true), (369.5, true),
                                 (185, false), (-200, false), (360, false), (-12, false)] as [(CGFloat, Bool)] {
            positions.places["wisdom"] = .init(minX: minX, width: 370)
            XCTAssertEqual(positions.restsOnAnotherPage(than: "wisdom"), expected, "\(minX)")
        }
    }

    private let zone = TimeZone(identifier: "America/Chicago")!
    private func day(_ s: String) -> JournalDay { TodayEditorModel.parse(s, timeZone: zone)! }

    /// Criteria 4–5: bundled (works offline) and the same line web shows.
    func testAffirmationUsesTheWebRotationForTheLocalDate() throws {
        let library = try XCTUnwrap(DailyAffirmation.library, "bundled, works offline")
        XCTAssertEqual(DailyAffirmation.text(for: day("2026-11-23")), library.items[192])
        XCTAssertEqual(DailyAffirmation.text(for: day("2028-02-29")), library.items[361])
        XCTAssertNotEqual(DailyAffirmation.text(for: day("2026-11-23")), DailyAffirmation.text(for: day("2026-11-24")))
    }

    /// Criterion 7: a new day opens on the first page (Wisdom); within a day
    /// the stored page is kept.
    func testEachDayOpensOnWisdomAndKeepsThePageWithinTheDay() {
        let ids = ["wisdom", "affirmation"]
        XCTAssertEqual(TodayCardSelection.page(stored: nil, today: "2026-11-23", pageIds: ids), "wisdom")
        XCTAssertEqual(TodayCardSelection.page(stored: "", today: "2026-11-23", pageIds: ids), "wisdom")
        let kept = TodayCardSelection.stored(today: "2026-11-23", pageId: "affirmation")
        XCTAssertEqual(TodayCardSelection.page(stored: kept, today: "2026-11-23", pageIds: ids), "affirmation")
        XCTAssertEqual(TodayCardSelection.page(stored: kept, today: "2026-11-24", pageIds: ids), "wisdom", "new day")
        XCTAssertEqual(TodayCardSelection.page(stored: "2026-11-23|readers", today: "2026-11-23", pageIds: ids), "wisdom",
                       "a page that isn't offered falls back to the first")
        XCTAssertEqual(TodayCardSelection.page(stored: kept, today: "2026-11-23", pageIds: ["affirmation"]), "affirmation")
        XCTAssertNil(TodayCardSelection.page(stored: kept, today: "2026-11-23", pageIds: []))
    }

    /// VoiceOver's adjust (criterion 2) moves one page and doesn't wrap.
    func testAdjustStepsOnePageWithoutWrapping() {
        XCTAssertEqual(TodayCardSelection.step(from: 0, by: 1, count: 2), 1)
        XCTAssertEqual(TodayCardSelection.step(from: 1, by: 1, count: 2), 1)
        XCTAssertEqual(TodayCardSelection.step(from: 1, by: -1, count: 2), 0)
        XCTAssertEqual(TodayCardSelection.step(from: 0, by: -1, count: 2), 0)
        XCTAssertEqual(TodayCardSelection.step(from: 1, by: 1, count: 3), 2, "a third page is one more entry")
        XCTAssertEqual(TodayCardSelection.step(from: 0, by: 1, count: 0), 0)
    }

    /// Spec Q1: no card title until Seth picks one; pages carry their labels.
    func testNoCardTitleAndPageLabels() {
        XCTAssertNil(TodayCardCopy.title)
        XCTAssertEqual(TodayCardCopy.wisdomLabel, "Daily Wisdom")
        XCTAssertEqual(TodayCardCopy.affirmationLabel, "Daily Affirmation")
    }

    /// Every file in the built app, minus the hosted test bundle (the
    /// `.xctest` Xcode copies into PlugIns only to run these tests; it never
    /// ships, and it holds `readers_guard.json`).
    private static func appFiles() throws -> [URL] {
        let app = Bundle(for: JournalStore.self).bundleURL
        let all = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.allObjects as? [URL])
        return all.filter { !$0.pathComponents.contains { $0.hasSuffix(".xctest") } }
    }

    /// Criterion 8: nothing from the web's teachings ships in the app. Walks
    /// the built app bundle, including DailyContent's resource bundle.
    func testNoTeachingDataInTheAppBundle() throws {
        let urls = try Self.appFiles()
        XCTAssertTrue(urls.contains { $0.lastPathComponent == "affirmations.json" }, "the walk reaches the core resources")
        XCTAssertFalse(urls.contains { $0.lastPathComponent.lowercased().contains("teaching") })
        for url in urls where url.pathExtension == "json" {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains("scriptureQuote"), url.lastPathComponent)
        }
    }

    /// Spec 1–3 / AC 1 and Readers B1: Wisdom, Affirmation, then Daily
    /// Readers when there's a Reader; a missing page leaves no gap.
    func testPagesAreWisdomAffirmationThenReaders() {
        XCTAssertEqual(TodayCardKind.allCases, [.wisdom, .affirmation, .readers])
        let both = TodayCardPage.pages(wisdom: AnyView(EmptyView()), affirmation: AnyView(EmptyView()))
        XCTAssertEqual(both.map(\.kind), [.wisdom, .affirmation])
        XCTAssertEqual(both.map(\.label), ["Daily Wisdom", "Daily Affirmation"])
        let three = TodayCardPage.pages(wisdom: AnyView(EmptyView()), affirmation: AnyView(EmptyView()), readers: AnyView(EmptyView()))
        XCTAssertEqual(three.map(\.kind), [.wisdom, .affirmation, .readers])
        XCTAssertEqual(three.map(\.label), ["Daily Wisdom", "Daily Affirmation", "Daily Readers"])
        XCTAssertEqual(TodayCardPage.pages(wisdom: nil, affirmation: AnyView(EmptyView())).map(\.kind), [.affirmation],
                       "a missing page leaves no gap")
        XCTAssertTrue(TodayCardPage.pages(wisdom: nil, affirmation: nil).isEmpty)
    }

    /// AC 7: the journal's date string (and so the pick) is Gregorian in the
    /// zone, whatever calendar the device uses (Buddhist year 2569, Japanese
    /// Reiwa 8 for 2026).
    func testDateStringIgnoresTheDeviceCalendar() {
        let instant = ISO8601DateFormatter().date(from: "2026-11-23T18:00:00Z")!
        let day = JournalDay(containing: instant, timeZone: zone)
        XCTAssertEqual(day.dateString, "2026-11-23")
        for id in [Calendar.Identifier.buddhist, .japanese] {
            var cal = Calendar(identifier: id); cal.timeZone = zone
            XCTAssertNotEqual(cal.component(.year, from: instant), 2026, "the device calendar differs")
        }
        XCTAssertEqual(DailyAffirmation.text(for: day), DailyAffirmation.library?.items[192])
    }

    // MARK: - No Daily Readers text in the app (spec AC 11)

    struct Guard: Decodable { let gram: Int; let whole: [String]; let grams: [String] }

    /// gen.ts `readers-guard` normalisation: lower-case, NFKD, every run of
    /// anything but a letter or number (combining marks included, as JS
    /// `\p{L}\p{N}` excludes them) becomes one space, trimmed.
    private static let kept = CharacterSet.alphanumerics.subtracting(.nonBaseCharacters)

    private static func norm(_ t: String) -> String {
        let folded = t.lowercased().decomposedStringWithCompatibilityMapping
        var out = ""; var space = false
        for u in folded.unicodeScalars {
            if kept.contains(u) {
                if space && !out.isEmpty { out.append(" ") }
                space = false; out.unicodeScalars.append(u)
            } else { space = true }
        }
        return out
    }

    private static func h(_ t: String) -> String {
        SHA256.hash(data: Data(t.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Every string value in a JSON document.
    private static func strings(in json: Any) -> [String] {
        switch json {
        case let s as String: return [s]
        case let a as [Any]: return a.flatMap(strings(in:))
        case let d as [String: Any]: return d.flatMap { [$0.key] + strings(in: $0.value) }
        default: return []
        }
    }

    /// Strings in `text` that match a web teaching's title, body or quote
    /// (whole field, or any run of `gram` words).
    ///
    /// A whole-field match counts only from 3 words up: single words such as
    /// "patience" are Wisdom theme names and teaching titles alike.
    /// `approvedOverlaps` lists bundled strings (by hash of the normalised
    /// value) that share words with a teaching but are approved content with
    /// recorded provenance.
    static let approvedOverlaps: [String: String] = [
        // wisdom.json dhammapada-63-v2: Max Müller (1881, public domain),
        // which shares 8 words with a teaching's quote of the same verse.
        "d4e0a0910ee6c0d1": "Dhammapada 63, F. Max Müller, wisdom.json provenance",
    ]

    /// The reviewed Readers export (Audit M1 on #60). The exemption below is
    /// granted only while the bundled values hash to this pin, so a change to
    /// any exempt passage or attribution fails closed until someone edits
    /// these constants in a reviewed commit. Re-pin only from a fresh export
    /// of an approved gratefulday commit (scripts/fixtures/README.md).
    static let pinnedReadersCommit = "1f121d8"
    static let pinnedPassagesSha256 = "15fe71768aee6c91abc2faf6fe4ae56d06bf0c0843d268700b77030a1dad6582"
    /// SHA-256 of the distinct exempt values (passages and attributions),
    /// sorted by UTF-8 bytes and joined with "\n".
    static let pinnedExemptSetSha256 = "5e51265bdcf1a77eed23daab24c88b706194b8afff58c81bd63ab24971bf355c"

    static func exemptSetSha256(_ values: Set<String>) -> String {
        let joined = values.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }.joined(separator: "\n")
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Daily Readers' verified passages and attribution lines, exactly as
    /// bundled. They may share words with the old teachings (some verses were
    /// right), and are approved by provenance (gate D, P275 §b). Only an exact
    /// whole value is exempt; anything else in any file, including other
    /// fields of readers.json, is still scanned. Empty (no exemption) unless
    /// the bundled values match the reviewed pin.
    static let verifiedReaders: Set<String> = {
        let values = Set((DailyReaders.library?.items ?? []).filter(\.isVerified).flatMap { [$0.passage, $0.attribution].compactMap { $0 } })
        return exemptSetSha256(values) == pinnedExemptSetSha256 ? values : []
    }()

    /// Audit M1: the bundled export is the reviewed one. A planted passage
    /// with a recomputed `passagesSha256` fails here, and loses its exemption.
    func testReadersExportMatchesTheReviewedPin() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        XCTAssertEqual(lib.sourceCommit, Self.pinnedReadersCommit)
        XCTAssertEqual(lib.passagesSha256, Self.pinnedPassagesSha256)
        let values = Set(lib.items.filter(\.isVerified).flatMap { [$0.passage, $0.attribution].compactMap { $0 } })
        XCTAssertEqual(Self.exemptSetSha256(values), Self.pinnedExemptSetSha256)
        XCTAssertEqual(Self.verifiedReaders, values, "the exemption is in force only at the pin")
        var planted = values; planted.insert("a planted passage")
        XCTAssertNotEqual(Self.exemptSetSha256(planted), Self.pinnedExemptSetSha256)
    }

    static func readersMatches(in text: String, guard g: Guard, approved: Set<String> = verifiedReaders) -> [String] {
        let whole = Set(g.whole), grams = Set(g.grams)
        let values = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]))
            .map(strings(in:)) ?? [text]
        return values.filter { v in
            guard !approved.contains(v) else { return false }
            let n = norm(v)
            guard !n.isEmpty, approvedOverlaps[h(n)] == nil else { return false }
            let w = n.split(separator: " ")
            if w.count >= 3, whole.contains(h(n)) { return true }
            guard w.count >= g.gram else { return false }
            return (0...(w.count - g.gram)).contains { grams.contains(h(w[$0..<($0 + g.gram)].joined(separator: " "))) }
        }
    }

    private func readersGuard() throws -> Guard {
        let url = try XCTUnwrap(Bundle(for: TodayCardTests.self).url(forResource: "readers_guard", withExtension: "json"))
        let g = try JSONDecoder().decode(Guard.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(g.grams.count, 10_000, "the guard covers all 252 teachings")
        return g
    }

    /// Scans every text resource in the built app (and DailyContent's
    /// bundle inside it) against hashes of the web's teachings. The test
    /// bundle holds hashes only, never the text.
    func testNoReadersTextInTheAppBundle() throws {
        let g = try readersGuard()
        let urls = try Self.appFiles()
        XCTAssertTrue(urls.contains { $0.lastPathComponent == "affirmations.json" }, "the walk reaches the core resources")
        XCTAssertTrue(urls.contains { $0.lastPathComponent == "wisdom.json" })
        XCTAssertFalse(urls.contains { $0.lastPathComponent.lowercased().contains("teaching") })
        var scanned = 0
        for url in urls where ["json", "strings", "txt", "plist", "md"].contains(url.pathExtension) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            XCTAssertEqual(Self.readersMatches(in: text, guard: g), [], url.lastPathComponent)
        }
        XCTAssertGreaterThanOrEqual(scanned, 2)
    }

    /// The guard catches a planted line, even re-cased and re-punctuated.
    /// No teaching text may sit in the test bundle, so the planted line's hash
    /// goes into a copy of the guard. (Audit plants a real quote by hand.)
    func testGuardCatchesAPlantedLine() throws {
        let g = try readersGuard()
        let line = "a planted line of eight or more words for the guard test"
        let words = Self.norm(line).split(separator: " ")
        let planted = Guard(gram: g.gram, whole: g.whole, grams: g.grams + [Self.h(words[2..<10].joined(separator: " "))])
        let json = #"{"items": ["fine", "A  PLANTED line, of eight -- or more words; for the guard test!"]}"#
        XCTAssertEqual(Self.readersMatches(in: json, guard: planted).count, 1)
        XCTAssertEqual(Self.readersMatches(in: json, guard: g), [])
    }

    /// Gate D: only the exact verified Reader values are exempt. Some
    /// bundled passages do share words with the old teachings; without the
    /// exemption the guard flags them, and a passage changed by one word
    /// is flagged again.
    func testOnlyExactVerifiedReadersAreExempt() throws {
        let g = try readersGuard()
        let lib = try XCTUnwrap(DailyReaders.library)
        let overlapping = lib.items.compactMap(\.passage).filter { !Self.readersMatches(in: $0, guard: g, approved: []).isEmpty }
        XCTAssertFalse(overlapping.isEmpty, "some verified passages overlap the old teachings")
        var editedStillFlagged = 0
        for passage in overlapping {
            XCTAssertEqual(Self.readersMatches(in: passage, guard: g), [], "an exact verified passage is approved")
            // Long overlaps (8-word runs) still match after an edit; the
            // exemption must not cover the edited value.
            let edited = "Indeed " + passage
            if !Self.readersMatches(in: edited, guard: g, approved: []).isEmpty {
                XCTAssertEqual(Self.readersMatches(in: edited, guard: g), [edited], "an edited passage isn't exempt")
                editedStillFlagged += 1
            }
        }
        XCTAssertGreaterThan(editedStillFlagged, 0)
    }
}

/// Item 10 (Seth, 5dabbb8e): the card is as tall as its current page.
@MainActor
final class TodayCardHeightTests: XCTestCase {
    private final class Box: @unchecked Sendable { var height: CGFloat = 0 }

    private func settledHeight(_ selection: String, size: DynamicTypeSize) -> CGFloat {
        let box = Box()
        let pages = TodayCardPage.pages(
            wisdom: AnyView(Color.clear.frame(height: 500)),
            affirmation: AnyView(AffirmationPage(text: "Short.")),
            readers: AnyView(Color.clear.frame(height: 300)))
        let root = ScrollView {
            TodayCard(pages: pages, selection: .constant(selection))
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { box.height = $0 }
        }.dynamicTypeSize(size)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 874))
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        // The measured height arrives after the first pass.
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        window.layoutIfNeeded()
        window.isHidden = true
        return box.height
    }

    func testCardTakesTheCurrentPagesHeight() {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let wisdom = settledHeight("wisdom", size: size)
            let affirmation = settledHeight("affirmation", size: size)
            let readers = settledHeight("readers", size: size)
            // At the default size the labels are one line each, so only the
            // content differs; at AX5 "Daily Readers" may wrap.
            if size == .large { XCTAssertEqual(wisdom - readers, 200, accuracy: 1) }
            XCTAssertGreaterThan(wisdom, readers, "\(size)")
            XCTAssertLessThan(affirmation, readers, "\(size)")
            XCTAssertGreaterThan(affirmation, 100, "\(size)")
        }
    }
}

/// Item 9: "Day N of 365", in the user's calendar and time zone.
final class DayOfYearTests: XCTestCase {
    private func line(_ date: String, zone: String, calendar id: Calendar.Identifier = .gregorian) throws -> DayOfYear {
        let zone = try XCTUnwrap(TimeZone(identifier: zone))
        var gregorian = Calendar(identifier: .gregorian), calendar = Calendar(identifier: id)
        gregorian.timeZone = zone
        calendar.timeZone = zone
        let p = date.split(separator: "-").compactMap { Int($0) }
        // One minute to midnight: a UTC reading would already be the next day.
        let instant = try XCTUnwrap(gregorian.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 23, minute: 59)))
        return try XCTUnwrap(DayOfYear(day: DailyEntry.Day(containing: instant, timeZone: zone), calendar: calendar))
    }

    func testYearEdges() throws {
        for zone in ["America/Chicago", "Pacific/Kiritimati", "UTC"] {
            let cases = [("2026-01-01", 1, 365), ("2026-12-31", 365, 365), ("2028-01-01", 1, 366),
                         ("2028-02-29", 60, 366), ("2028-12-31", 366, 366), ("2100-12-31", 365, 365)]
            for (date, number, count) in cases {
                let line = try line(date, zone: zone)
                XCTAssertEqual(line.number, number, "\(date) \(zone)")
                XCTAssertEqual(line.count, count, "\(date) \(zone)")
            }
        }
    }

    func testText() throws {
        let line = try line("2026-12-12", zone: "America/Chicago")
        XCTAssertEqual(line.dayText + line.ofText, "Day 346 of 365")
    }

    /// A user on another calendar sees that calendar's own year, as in the
    /// date title: the number never passes the count.
    func testOtherCalendarsStayConsistent() throws {
        for id in [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura] {
            let line = try line("2026-12-31", zone: "UTC", calendar: id)
            XCTAssertTrue((1...line.count).contains(line.number), "\(id): \(line)")
        }
        let buddhist = try line("2028-12-31", zone: "UTC", calendar: .buddhist)
        XCTAssertEqual(buddhist.number, 366)
        XCTAssertEqual(buddhist.count, 366)
    }
}
