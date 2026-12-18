import CryptoKit
import XCTest
@testable import DailyContent
@testable import GratefulDayCore

final class DayAndWisdomTests: XCTestCase {
    struct Dates: Decodable {
        struct Zone: Decodable { let tz: String; let rows: [Row] }
        struct Row: Decodable { let instant: Int; let d: String; let day: Int; let published_at: Int; let alt: String }
        let zones: [Zone]
    }

    /// Same instant, six zones (UTC−10 to UTC+14): d, day, published_at and the
    /// alt text all match web's gratitudeUtils.
    func testDayMatchesWebInEveryZone() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "web_dates", withExtension: "json", subdirectory: "Fixtures"))
        let dates = try JSONDecoder().decode(Dates.self, from: Data(contentsOf: url))
        XCTAssertEqual(dates.zones.count, 6)
        for zone in dates.zones {
            let tz = try XCTUnwrap(TimeZone(identifier: zone.tz))
            for r in zone.rows {
                let day = DailyEntry.Day(containing: Date(timeIntervalSince1970: TimeInterval(r.instant)), timeZone: tz)
                let label = "\(zone.tz) @ \(r.instant)"
                XCTAssertEqual(day.dateString, r.d, label)
                XCTAssertEqual(day.dayOfYear, r.day, label)
                XCTAssertEqual(day.publishedAt, r.published_at, label)
                XCTAssertEqual("Daily reflection entry for \(day.displayDate) (Day \(day.dayOfYear))", r.alt, label)
            }
        }
    }

    struct Samples: Decodable { struct Row: Decodable { let date: String; let id: String? }; let rows: [Row] }

    /// Every local date from 2026-09-01 to 2028-12-31 picks the same wisdom item as web.
    func testWisdomSelectionMatchesWebForEveryDate() throws {
        let lib = try WisdomLibrary.bundled()
        let url = try XCTUnwrap(Bundle.module.url(forResource: "wisdom_samples", withExtension: "json", subdirectory: "Fixtures"))
        let samples = try JSONDecoder().decode(Samples.self, from: Data(contentsOf: url))
        XCTAssertEqual(samples.rows.count, 853)
        for r in samples.rows { XCTAssertEqual(lib.item(forDate: r.date)?.id, r.id, r.date) }
    }

    func testEveryScheduledWisdomItemExists() throws {
        let lib = try WisdomLibrary.bundled()
        for s in lib.schedules { for id in s.itemIds { XCTAssertNotNil(lib.items[id], id) } }
        XCTAssertFalse(lib.items.isEmpty)
    }

    // MARK: Passages replaced from 2027-01-14 (W55)

    /// Date, the passage it showed before, the one it shows now, and where
    /// that comes from.
    private static let replaced = [
        ("2027-01-14", "epictetus-xxx-v2", "epictetus-li-v2", "Section LI"),
        ("2027-02-17", "marcus-x-26-v2", "marcus-vii-22-v2", "Book VII, 22"),
        ("2027-03-07", "laozi-28-v2", "laozi-79-v2", "Chapter 79"),
        ("2027-03-09", "marcus-ix-37-v2", "marcus-vii-27-v2", "Book VII, 27"),
        ("2027-03-10", "dhammapada-242-v2", "dhammapada-118-v2", "Verse 118"),
        ("2027-05-06", "marcus-vii-36-v2", "marcus-vii-15-v2", "Book VII, 15"),
        ("2027-05-10", "dhammapada-211-v2", "dhammapada-223-v2", "Verse 223"),
        ("2027-06-13", "dhammapada-284-v2", "dhammapada-6-v2", "Verse 6"),
        ("2027-08-09", "marcus-x-25-v2", "marcus-xii-17-v2", "Book XII, 17"),
        ("2027-08-11", "marcus-x-28-v2", "marcus-vii-73-v2", "Book VII, 73"),
        ("2027-08-26", "dhammapada-308-v2", "dhammapada-163-v2", "Verse 163"),
        ("2027-09-14", "marcus-iv-28-v2", "marcus-iii-7-v2", "Book III, 7"),
        ("2028-02-18", "epictetus-xx-v2", "epictetus-xx-v3", "Section XX"),
        ("2028-03-13", "marcus-v-30-v2", "marcus-viii-59-v2", "Book VIII, 59"),
        ("2028-03-22", "epictetus-xl-v2", "epictetus-xxxv-v2", "Section XXXV"),
    ]

    /// `offset` days after the rotation's first day, 2026-09-22.
    private static func date(_ offset: Int) -> String {
        let first = ISO8601DateFormatter().date(from: "2026-09-22T00:00:00Z")!
        return String(ISO8601DateFormatter().string(from: first.addingTimeInterval(TimeInterval(offset) * 86_400)).prefix(10))
    }

    /// The 471 earlier items and their order are exactly as they were before
    /// the change (wisdom.json at 2966be7). Saved Wisdom history refers to
    /// these ids: never edit an item to make this pass.
    func testEarlierWisdomItemsAndOrderAreUnchanged() throws {
        let lib = try WisdomLibrary.bundled()
        XCTAssertEqual(lib.schedules.map(\.from), ["2026-09-12", "2026-09-22", "2027-01-14"])
        let items = try lib.schedules.prefix(2).flatMap(\.itemIds).map { try XCTUnwrap(lib.items[$0], $0) }
        XCTAssertEqual(items.count, 471)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let hash = SHA256.hash(data: try encoder.encode(items)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hash, "3bab16fc96d980771592636a310dd9366e8be5db6500bd46b73ff35dad7af89b")
    }

    /// Every date before 2027-01-14 shows what it showed before. In the 465
    /// days from then, and in the next 465, only the 15 passages differ.
    func testOnlyTheReplacedPassagesChangeAndOnlyFromJanuary14() throws {
        let lib = try WisdomLibrary.bundled()
        let first = lib.schedules[0].itemIds, before = lib.schedules[1].itemIds
        XCTAssertEqual(before.count, 465)
        for offset in -10..<0 { XCTAssertEqual(lib.item(forDate: Self.date(offset))?.id, first[(offset + 10) % first.count]) }
        for offset in 0..<114 { XCTAssertEqual(lib.item(forDate: Self.date(offset))?.id, before[offset], Self.date(offset)) }
        XCTAssertEqual(Self.date(114), "2027-01-14")
        for (start, checksDates) in [(114, true), (114 + 465, false)] {
            var changes: [[String]] = []
            for offset in start..<start + 465 {
                let now = try XCTUnwrap(lib.item(forDate: Self.date(offset)), Self.date(offset))
                let old = before[offset % before.count]
                if now.id != old { changes.append([checksDates ? Self.date(offset) : "", old, now.id]) }
            }
            XCTAssertEqual(changes, Self.replaced.map { [checksDates ? $0.0 : "", $0.1, $0.2] })
        }
    }

    /// Each new passage keeps the old one's reading, question, theme, author
    /// and book, and cites its own section.
    func testReplacementsKeepTheReadingAndCiteTheirOwnSection() throws {
        let lib = try WisdomLibrary.bundled()
        XCTAssertEqual(lib.items.count, 471 + 15)
        for (_, oldId, newId, location) in Self.replaced {
            let old = try XCTUnwrap(lib.items[oldId], oldId), new = try XCTUnwrap(lib.items[newId], newId)
            XCTAssertNotEqual(new.text, old.text, newId)
            XCTAssertEqual(new.interpretation, old.interpretation, newId)
            XCTAssertEqual(new.prompt, old.prompt, newId)
            XCTAssertEqual(new.themes, old.themes, newId)
            XCTAssertEqual([new.author, new.source, new.era], [old.author, old.source, old.era], newId)
            XCTAssertEqual([new.provenance?.wording, new.provenance?.url, new.provenance?.credit],
                           [old.provenance?.wording, old.provenance?.url, old.provenance?.credit], newId)
            XCTAssertEqual(new.provenance?.location, location, newId)
        }
    }

    /// The new passages exactly as Seth approved them (W55, W56). Taken from
    /// the approved list, not from wisdom.json, so a typo there fails.
    private static let approvedWording = [
        "epictetus-li-v2": "Let whatever appears to be the best be to you an inviolable law.",
        "marcus-vii-22-v2": "It is peculiar to man to love even those who do wrong. And this happens, if when they do wrong it occurs to thee that they are kinsmen, and that they do wrong through ignorance and unintentionally.",
        "laozi-79-v2": "In the Way of Heaven, there is no partiality of love; it is always on the side of the good man.",
        "marcus-vii-27-v2": "Think not so much of what thou hast not as of what thou hast: but of the things which thou hast select the best, and then reflect how eagerly they would have been sought, if thou hadst them not.",
        "dhammapada-118-v2": "If a man does what is good, let him do it again; let him delight in it: happiness is the outcome of good.",
        "marcus-vii-15-v2": "Whatever any one does or says, I must be good; just as if the gold, or the emerald, or the purple were always saying this, Whatever any one does or says, I must be emerald and keep my color.",
        "dhammapada-223-v2": "Let a man overcome anger by love, let him overcome evil by good; let him overcome the greedy by liberality, the liar by truth!",
        "dhammapada-6-v2": "The world does not know that we must all come to an end here;—but those who know it, their quarrels cease at once.",
        "marcus-xii-17-v2": "If it is not right, do not do it: if it is not true, do not say it.",
        "marcus-vii-73-v2": "When thou hast done a good act and another has received it, why dost thou still look for a third thing besides these, as fools do, either to have the reputation of having done a good act or to obtain a return?",
        "dhammapada-163-v2": "Bad deeds, and deeds hurtful to ourselves, are easy to do; what is beneficial and good, that is very difficult to do.",
        "marcus-iii-7-v2": "Never value anything as profitable to thyself which shall compel thee to break thy promise, to lose thy self-respect, to hate any man, to suspect, to curse, to act the hypocrite, to desire anything which needs walls and curtains.",
        "epictetus-xx-v3": "Try, therefore, in the first place, not to be bewildered by appearances. For if you once gain time and respite, you will more easily command yourself.",
        "marcus-viii-59-v2": "Men exist for the sake of one another. Teach them then or bear with them.",
        "epictetus-xxxv-v2": "When you do anything from a clear judgment that it ought to be done, never shrink from being seen to do it, even though the world should misunderstand it.",
    ]

    func testNewPassagesHaveTheApprovedWording() throws {
        let lib = try WisdomLibrary.bundled()
        XCTAssertEqual(Set(Self.approvedWording.keys), Set(Self.replaced.map { $0.2 }))
        for (id, text) in Self.approvedWording { XCTAssertEqual(lib.items[id]?.text, text, id) }
    }

    /// Spec §1.8: a day rebuilt from stored identity keeps every web-computed
    /// field, in every zone, including the alt text's date.
    func testDayFromStoredIdentityMatchesWeb() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "web_dates", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Dates.self, from: Data(contentsOf: url))
        for zone in fixture.zones {
            for row in zone.rows {
                let day = try XCTUnwrap(DailyEntry.Day(dateString: row.d, dayOfYear: row.day, publishedAt: row.published_at))
                XCTAssertEqual(day.dateString, row.d)
                XCTAssertEqual(day.dayOfYear, row.day)
                XCTAssertEqual(day.publishedAt, row.published_at)
                let event = try DailyEntry.template(day: day, notes: ["x"])
                XCTAssertEqual(event.tags.first { $0.first == "alt" }?[1], row.alt, "\(zone.tz) \(row.d)")
            }
        }
        XCTAssertNil(DailyEntry.Day(dateString: "2026-02-30", dayOfYear: 61, publishedAt: 1))
        XCTAssertNil(DailyEntry.Day(dateString: "2026-02-01", dayOfYear: 0, publishedAt: 1))
    }
}
