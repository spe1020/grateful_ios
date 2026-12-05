import XCTest
import SwiftUI
import GratefulDayCore
@testable import GratefulDay

/// Daily Readers app side (P275 §b): the Today page at the default weights.
@MainActor
final class DailyReadersTests: XCTestCase {
    func testCopy() {
        XCTAssertEqual(ReadersCopy.label, "Daily Readers")
    }

    /// The page shows web's pick at the default weights (every tradition 80).
    func testTodayUsesTheDefaultWeights() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        let day = JournalDay(containing: ISO8601DateFormatter().date(from: "2026-12-05T18:00:00Z")!, timeZone: TimeZone(identifier: "America/Chicago")!)
        XCTAssertEqual(DailyReaders.reader(for: day)?.id, lib.reader(forDate: "2026-12-05", weights: lib.defaultWeights)?.id)
        XCTAssertEqual(lib.defaultWeights.values.sorted(), Array(repeating: 80, count: 6))
    }
}

/// Spec item 8: every verified passage and its attribution get their full
/// height on the Today card at the largest text sizes, not just today's.
@MainActor
final class ReaderPageLayoutTests: XCTestCase {
    private final class Box: @unchecked Sendable { var sizes: [WisdomCardLayoutPart: CGSize] = [:] }

    func testEveryPassageGetsItsFullHeight() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        let items = lib.items.filter(\.isVerified)
        XCTAssertGreaterThan(items.count, 180)
        let wisdom = try XCTUnwrap(DailyWisdom.library?.item(forDate: "2026-12-05"))
        for (size, width) in [(DynamicTypeSize.accessibility5, CGFloat(375)), (.accessibility5, 440), (.large, 375)] {
            var squeezed: [String] = []
            for item in items {
                let box = Box()
                let pages = TodayCardPage.pages(
                    wisdom: AnyView(WisdomCard(item: wisdom, isPinned: false) {}),
                    affirmation: AnyView(AffirmationPage(text: "Short.")),
                    readers: AnyView(ReaderPage(item: item)))
                let root = ScrollView {
                    TodayCard(pages: pages, selection: .constant("readers"))
                        .padding(.horizontal, GDSpacing.medium)
                }
                .dynamicTypeSize(size)
                .environment(\.wisdomCardLayout) { part, laidOut in box.sizes[part] = laidOut }
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 874))
                window.rootViewController = UIHostingController(rootView: root)
                window.makeKeyAndVisible()
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                window.layoutIfNeeded()
                window.isHidden = true
                let expected: [(WisdomCardLayoutPart, Text)] = [
                    (.readersPassage, Text(item.passage ?? "").font(GDFont.wisdomPassage)),
                    (.readersAttribution, Text("— \(item.attribution ?? "")").font(GDFont.sectionLabel)),
                ]
                for (part, text) in expected {
                    guard let laidOut = box.sizes[part] else { squeezed.append("\(item.id) \(part) (no layout)"); continue }
                    let full = UIHostingController(rootView: text.dynamicTypeSize(size))
                        .sizeThatFits(in: CGSize(width: laidOut.width, height: .greatestFiniteMagnitude)).height
                    if laidOut.height < full - 0.5 { squeezed.append("\(item.id) \(part) (\(laidOut.height) of \(full) pt)") }
                }
            }
            XCTAssertTrue(squeezed.isEmpty, "\(size) at \(Int(width)) pt: \(squeezed.count) squeezed, first: \(squeezed.prefix(5))")
        }
    }
}
