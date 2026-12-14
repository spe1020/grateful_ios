import XCTest
import SwiftUI
import UIKit
import WidgetKit
@testable import GratefulDay

/// The Gratitude widget's question is never cut off or broken inside a word,
/// at every text size, on the smallest and largest phones (UX spec AC 5, 6).
@MainActor
final class GratitudeWidgetLayoutTests: XCTestCase {
    /// Widget sizes in points: a 375 pt phone with Display Zoom on, the SE,
    /// and the largest phones.
    private let sizes: [(name: String, family: WidgetFamily, size: CGSize)] = [
        ("small-zoomed", .systemSmall, CGSize(width: 141, height: 141)),
        ("small-SE", .systemSmall, CGSize(width: 148, height: 148)),
        ("small-max", .systemSmall, CGSize(width: 170, height: 170)),
        ("medium-zoomed", .systemMedium, CGSize(width: 292, height: 141)),
        ("medium-SE", .systemMedium, CGSize(width: 321, height: 148)),
        ("medium-max", .systemMedium, CGSize(width: 364, height: 170)),
    ]
    /// iOS's default widget margin.
    private let margin: CGFloat = 16

    private func scaled(_ size: CGFloat, _ type: DynamicTypeSize) -> CGFloat {
        UIFontMetrics(forTextStyle: .title3).scaledValue(
            for: size, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type)))
    }

    private func serif(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        return UIFont(descriptor: base.fontDescriptor.withDesign(.serif)!, size: size)
    }

    func testCandidatesGoDownToTheSmallestSize() {
        typealias C = GratitudeWidgetType.Candidate
        XCTAssertEqual(GratitudeWidgetType.candidates(scaledSize: 17.7, largest: 26, isAccessibilitySize: false),
                       [C(size: 17, showsSun: true), C(size: 17, showsSun: false), C(size: 16, showsSun: true),
                        C(size: 16, showsSun: false), C(size: 15, showsSun: true), C(size: 15, showsSun: false)])
        XCTAssertEqual(GratitudeWidgetType.candidates(scaledSize: 60, largest: 17, isAccessibilitySize: true),
                       [17, 16, 15].map { C(size: $0, showsSun: false) })
        XCTAssertEqual(GratitudeWidgetType.candidates(scaledSize: 14, largest: 26, isAccessibilitySize: true),
                       [C(size: 14, showsSun: false)], "smaller text settings aren't raised to 15")
    }

    /// Whether the content fits a widget of `size`, at its full height.
    private func fits(_ candidate: GratitudeWidgetType.Candidate, _ size: CGSize) -> Bool {
        let host = UIHostingController(rootView: GratitudeWidgetContent(size: candidate.size, showsSun: candidate.showsSun))
        host.safeAreaRegions = []
        let height = host.sizeThatFits(in: CGSize(width: size.width - 2 * margin, height: .greatestFiniteMagnitude)).height
        return height <= size.height - 2 * margin
    }

    /// What the widget shows: the first candidate that fits, as its
    /// `ViewThatFits` picks. Nil if none does.
    private func shown(_ family: WidgetFamily, _ size: CGSize, _ dynamicType: DynamicTypeSize) -> GratitudeWidgetType.Candidate? {
        let type = GratitudeWidgetType(family)
        return GratitudeWidgetType.candidates(scaledSize: scaled(type.size, dynamicType), largest: type.largest,
                                              isAccessibilitySize: dynamicType.isAccessibilitySize)
            .first { fits($0, size) }
    }

    /// Prep, 249147c0: something always fits, so the widget never draws past
    /// its edge, and a bigger text setting never makes the question smaller.
    func testTheQuestionFitsAndNeverShrinksAsTextGrows() throws {
        for (name, family, size) in sizes {
            var previous: CGFloat = 0
            for dynamicType in DynamicTypeSize.allCases.sorted() {
                let choice = try XCTUnwrap(shown(family, size, dynamicType), "\(name) at \(dynamicType)")
                print("WIDGET-FIT \(name) \(dynamicType) \(choice.size) pt\(choice.showsSun ? ", sun" : "")")
                XCTAssertGreaterThanOrEqual(choice.size, previous, "\(name) at \(dynamicType)")
                previous = choice.size
            }
        }
    }

    /// The sun stays at the default text size. Elsewhere it shows only where
    /// the question couldn't be a point bigger without it.
    func testTheSunGivesWayOnlyWhenTheWordsNeedTheRoom() throws {
        for (name, family, size) in sizes {
            let type = GratitudeWidgetType(family)
            XCTAssertEqual(shown(family, size, .large), .init(size: type.size, showsSun: true), name)
            for dynamicType in DynamicTypeSize.allCases {
                let choice = try XCTUnwrap(shown(family, size, dynamicType))
                if dynamicType.isAccessibilitySize {
                    XCTAssertFalse(choice.showsSun, "\(name) at \(dynamicType)")
                } else if choice.showsSun {
                    let wanted = min(scaled(type.size, dynamicType), type.largest).rounded(.down)
                    XCTAssertTrue(choice.size == wanted || !fits(.init(size: choice.size + 1, showsSun: false), size),
                                  "\(name) at \(dynamicType)")
                } else {
                    XCTAssertFalse(fits(.init(size: choice.size, showsSun: true), size), "\(name) at \(dynamicType)")
                }
            }
        }
    }

    /// Text wraps inside a word only when the word is wider than the line.
    func testNoWordIsWiderThanTheWidget() {
        let words = GratitudeQuestion.text.split(separator: " ").map(String.init)
        for (name, family, size) in sizes {
            let font = serif(GratitudeWidgetType(family).largest)
            for word in words {
                let width = (word as NSString).size(withAttributes: [.font: font]).width
                XCTAssertLessThanOrEqual(width.rounded(.up), size.width - 2 * margin, "\(word), \(name)")
            }
        }
    }

    /// Prep's renders (UX spec §8): the real view, light and dark, from
    /// default to largest text, smallest and largest phones. Written to
    /// WIDGET_SHOTS_DIR (default /tmp/gd-widget-shots).
    func testRenders() throws {
        let path = ProcessInfo.processInfo.environment["WIDGET_SHOTS_DIR"] ?? "/tmp/gd-widget-shots"
        let out = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (name, family, size) in sizes {
            for (label, dynamicType) in [("default", DynamicTypeSize.large), ("xLarge", .xLarge),
                                         ("xxxLarge", .xxxLarge), ("AX5", .accessibility5)] {
                for style in [UIUserInterfaceStyle.light, .dark] {
                    let host = UIHostingController(rootView: GratitudeWidgetView(family: family)
                        .padding(margin)
                        .background(GDColor.todayCard)
                        .dynamicTypeSize(dynamicType))
                    host.safeAreaRegions = []  // a widget has none
                    let window = UIWindow(windowScene: scene)
                    window.overrideUserInterfaceStyle = style
                    window.frame = CGRect(origin: .zero, size: size)
                    window.rootViewController = host
                    window.isHidden = false
                    window.layoutIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                    window.layoutIfNeeded()
                    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let file = "gratitude_\(name)_\(label)_\(style == .dark ? "dark" : "light").png"
                    try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(file))
                    window.isHidden = true
                }
            }
        }
    }
}
