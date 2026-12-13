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

    func testStepsGoDownToTheSmallestSize() {
        XCTAssertEqual(GratitudeWidgetType.steps(from: 20), [20, 18, 16, 15])
        XCTAssertEqual(GratitudeWidgetType.steps(from: 19), [19, 17, 15])
        XCTAssertEqual(GratitudeWidgetType.steps(from: 14), [14], "smaller text settings aren't raised to 15")
    }

    /// One of the sizes always fits, so the widget never draws past its edge.
    func testASizeAlwaysFits() {
        for (name, family, size) in sizes {
            let width = size.width - 2 * margin, height = size.height - 2 * margin
            let type = GratitudeWidgetType(family)
            for dynamicType in DynamicTypeSize.allCases {
                let steps = GratitudeWidgetType.steps(from: min(scaled(type.size, dynamicType), type.largest))
                let fitting = steps.first { step in
                    let host = UIHostingController(rootView: GratitudeWidgetContent(
                        size: step, showsSun: !dynamicType.isAccessibilitySize))
                    host.safeAreaRegions = []
                    return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height <= height
                }
                print("WIDGET-FIT \(name) \(dynamicType) \(fitting.map { "\($0) pt" } ?? "none")")
                XCTAssertNotNil(fitting, "\(name) at \(dynamicType)")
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

    /// Prep's renders (UX spec §8): the real view, light and dark, default
    /// and largest text, smallest and largest phones. Written to
    /// WIDGET_SHOTS_DIR (default /tmp/gd-widget-shots).
    func testRenders() throws {
        let path = ProcessInfo.processInfo.environment["WIDGET_SHOTS_DIR"] ?? "/tmp/gd-widget-shots"
        let out = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (name, family, size) in sizes {
            for dynamicType in [DynamicTypeSize.large, .accessibility5] {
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
                    let file = "gratitude_\(name)_\(dynamicType == .large ? "default" : "AX5")_\(style == .dark ? "dark" : "light").png"
                    try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(file))
                    window.isHidden = true
                }
            }
        }
    }
}
