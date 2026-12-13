import XCTest
import CryptoKit
@testable import DailyContent
@testable import GratefulDayCore

final class ReadersTests: XCTestCase {
    struct Samples: Decodable {
        let sets: [String: [String: Int]]
        let rows: [[String: Value]]
        enum Value: Decodable {
            case text(String), id(Int?)
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let s = try? c.decode(String.self) { self = .text(s) } else { self = .id(try c.decode(Int?.self)) }
            }
        }
    }

    private func samples() throws -> Samples {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "reader_samples", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Samples.self, from: Data(contentsOf: url))
    }

    /// Spec B2/B4: every local date 2026-01-01..2028-12-31 shows the same
    /// Reader as web's `getTeachingForDay`, at the default weights, an uneven
    /// set with one tradition at 0, an equal non-default set, and all 0.
    func testSelectionMatchesWebForEveryDateAndWeightSet() throws {
        let lib = try ReaderLibrary.bundled()
        let s = try samples()
        XCTAssertEqual(s.rows.count, 1096)
        XCTAssertEqual(Set(s.sets.keys), ["default", "weighted", "equalNonDefault", "allZero"])
        XCTAssertEqual(s.sets["default"], lib.defaultWeights)
        for row in s.rows {
            guard case .text(let date)? = row["date"] else { return XCTFail("row without date") }
            for (name, weights) in s.sets {
                guard case .id(let expected)? = row[name] else { return XCTFail("\(date) \(name)") }
                XCTAssertEqual(lib.reader(forDate: date, weights: weights)?.id, expected, "\(date) \(name)")
            }
        }
    }

    /// B4: with every tradition at 0, every tradition still appears.
    func testAllZeroShowsEveryTradition() throws {
        let lib = try ReaderLibrary.bundled()
        let zero = Dictionary(uniqueKeysWithValues: lib.traditions.map { ($0, 0) })
        let shown = Set((1...30).compactMap { lib.reader(forDate: String(format: "2026-01-%02d", $0), weights: zero)?.tradition })
        XCTAssertEqual(shown, Set(lib.traditions))
    }

    /// A tradition at 0 never appears while another is above 0.
    func testZeroWeightTraditionNeverShows() throws {
        let lib = try ReaderLibrary.bundled()
        var w = lib.defaultWeights; w["Stoic"] = 0; w["Christian"] = 55
        for day in 1...365 {
            let date = Self.date(2027, day)
            XCTAssertNotEqual(lib.reader(forDate: date, weights: w)?.tradition, "Stoic", date)
        }
    }

    /// Web mulberry32(seed)() reference values (node, teachingUtils.ts at a96591a).
    func testMulberry32MatchesJS() {
        XCTAssertEqual(ReaderLibrary.mulberry32First(0), 0.26642920868471265, accuracy: 0)
        XCTAssertEqual(ReaderLibrary.mulberry32First(2_044_634), 0.4658271640073508, accuracy: 0)
        XCTAssertEqual(ReaderLibrary.mulberry32First(-5), 0.48384718922898173, accuracy: 0)
    }

    /// Only verified, sourced passages ship; flagged items carry no text, and
    /// the passages are byte-for-byte the web export (P48, gate D).
    func testOnlyVerifiedSourcedPassagesShip() throws {
        let lib = try ReaderLibrary.bundled()
        XCTAssertEqual(lib.items.count, 252)
        XCTAssertEqual(lib.traditions, ["Christian", "Stoic", "Buddhist", "Taoist", "Jewish", "Islamic"])
        for item in lib.items {
            if item.status == "verified" {
                XCTAssertTrue(item.isVerified, "\(item.id)")
                let src = try XCTUnwrap(item.source)
                XCTAssertTrue(["public-domain-us", "cc0"].contains(src.rightsBasis), "\(item.id)")
                XCTAssertTrue(src.url.hasPrefix("https://"), "\(item.id)")
                XCTAssertFalse(src.edition.isEmpty || src.translator.isEmpty || src.reference.isEmpty, "\(item.id)")
            } else {
                XCTAssertEqual(item.status, "flagged", "\(item.id)")
                XCTAssertNil(item.passage, "\(item.id)"); XCTAssertNil(item.attribution, "\(item.id)"); XCTAssertNil(item.source, "\(item.id)")
            }
        }
        let joined = lib.items.filter(\.isVerified).compactMap(\.passage).joined(separator: "\n")
        let hex = SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, lib.passagesSha256)
        // Pinned to the reviewed export (Audit M1 on #60): a changed passage
        // can't pass by recomputing the hash stored in the same file.
        XCTAssertEqual(lib.sourceCommit, "1f121d8")
        XCTAssertEqual(hex, "15fe71768aee6c91abc2faf6fe4ae56d06bf0c0843d268700b77030a1dad6582")
        for t in lib.traditions {
            XCTAssertGreaterThanOrEqual(lib.items.filter { $0.tradition == t && $0.isVerified }.count, 30, t)
        }
    }

    func testInvalidDatesHaveNoReader() throws {
        let lib = try ReaderLibrary.bundled()
        for bad in ["", "2026-02-30", "2027-02-29", "not-a-date"] {
            XCTAssertNil(lib.reader(forDate: bad, weights: lib.defaultWeights), bad)
        }
    }

    private static func date(_ year: Int, _ day: Int) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(byAdding: .day, value: day - 1, to: cal.date(from: DateComponents(year: year, month: 1, day: 1))!)!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
