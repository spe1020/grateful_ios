import XCTest
@testable import GratefulDayCore

/// P377: the streak matches web's `streakUtils.ts` (spec §10 criteria 1–7).
final class StreakTests: XCTestCase {
    struct Samples: Decodable {
        struct Result: Decodable { let current, longest, total: Int; let todayCompleted: Bool }
        struct Case: Decodable { let today: String; let dates: [String]; let result: Result }
        struct Hint: Decodable { let current: Int; let hint: Bool; let next: Int? }
        struct Pick: Decodable { let current: Int; let pick: Int? }
        let cases: [Case]
        let hints: [Hint]
        let picks: [Pick]
    }

    private func samples() throws -> Samples {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "streak_samples", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Samples.self, from: Data(contentsOf: url))
    }

    func testMatchesWebOnEverySample() throws {
        let s = try samples()
        XCTAssertEqual(s.cases.count, 140)
        for c in s.cases {
            let r = Streak.calculate(Set(c.dates), today: c.today)
            XCTAssertEqual(r, Streak.Result(current: c.result.current, longest: c.result.longest,
                                            total: c.result.total, todayDone: c.result.todayCompleted), c.today)
        }
    }

    func testHintAndNextMatchWebFrom0To400() throws {
        for h in try samples().hints {
            XCTAssertEqual(Streak.showsHint(h.current), h.hint, "\(h.current)")
            XCTAssertEqual(Streak.nextMilestone(after: h.current), h.next, "\(h.current)")
        }
    }

    /// Web's pick for a long-standing journal with nothing celebrated: the
    /// highest streak milestone reached (iOS keeps the same tier rule).
    func testHighestStreakMilestoneMatchesWebFrom0To400() throws {
        for p in try samples().picks {
            XCTAssertEqual(Streak.streakMilestones.filter { $0 <= p.current }.max(), p.pick, "\(p.current)")
        }
    }

    // Criteria 1–4, written out.
    func testEmpty() {
        XCTAssertEqual(Streak.calculate([], today: "2026-12-09"), .init(current: 0, longest: 0, total: 0, todayDone: false))
    }

    func testGraceDay() {
        XCTAssertEqual(Streak.calculate(["2026-12-09"], today: "2026-12-09").current, 1)
        XCTAssertTrue(Streak.calculate(["2026-12-09"], today: "2026-12-09").todayDone)
        let yesterday = Streak.calculate(["2026-12-08"], today: "2026-12-09")
        XCTAssertEqual(yesterday.current, 1)
        XCTAssertFalse(yesterday.todayDone)
        XCTAssertEqual(Streak.calculate(["2026-12-07"], today: "2026-12-09").current, 0)
    }

    func testGapAndLongest() {
        let dates: Set<String> = ["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04", "2026-12-08", "2026-12-09"]
        let r = Streak.calculate(dates, today: "2026-12-09")
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.longest, 4)
        XCTAssertEqual(r.total, 6)
    }

    func testInvalidDatesAreIgnored() {
        let r = Streak.calculate(["2026-02-28", "2026-02-30", "2026-13-01", "abc", "2026-3-01"], today: "2026-03-01")
        XCTAssertEqual(r.total, 1)
        XCTAssertEqual(r.current, 1, "Feb 28 is yesterday; Feb 30 doesn't exist")
    }

    /// Prep R1: a future date counts toward total and longest, never current.
    func testFutureDateCountsLikeWeb() {
        let r = Streak.calculate(["2026-12-08", "2026-12-10"], today: "2026-12-09")
        XCTAssertEqual(r.total, 2)
        XCTAssertEqual(r.current, 1)
    }

    func testStepsAcrossMonthYearAndLeapDay() {
        XCTAssertEqual(Streak.previousDay("2027-01-01"), "2026-12-31")
        XCTAssertEqual(Streak.previousDay("2028-03-01"), "2028-02-29")
        XCTAssertEqual(Streak.previousDay("2026-03-01"), "2026-02-28")
        XCTAssertNil(Streak.previousDay("2026-02-30"))
    }

    /// Criterion 5: the day step works on the date string, so DST (US
    /// spring/fall, and Santiago's midnight change) can't skip or repeat a day.
    func testDSTRunsCountEveryDayOnce() {
        for (start, n) in [("2026-03-01", 14), ("2026-10-25", 14), ("2026-04-01", 10), ("2026-09-01", 10)] {
            var dates: [String] = [start]
            for _ in 1..<n {
                var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
                let p = dates.last!.split(separator: "-").map { Int($0)! }
                let next = cal.date(byAdding: .day, value: 1, to: cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))!)!
                let c = cal.dateComponents([.year, .month, .day], from: next)
                dates.append(String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!))
            }
            let r = Streak.calculate(Set(dates), today: dates.last!)
            XCTAssertEqual(r.current, n, start)
            XCTAssertEqual(r.longest, n, start)
        }
    }

    // Criterion 6, written out.
    func testHintExamples() {
        XCTAssertTrue(Streak.showsHint(5))
        XCTAssertTrue(Streak.showsHint(26))
        XCTAssertFalse(Streak.showsHint(2))
        XCTAssertFalse(Streak.showsHint(20))
        XCTAssertFalse(Streak.showsHint(365))
        XCTAssertFalse(Streak.showsHint(400))
    }
}
