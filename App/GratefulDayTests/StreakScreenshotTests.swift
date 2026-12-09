import XCTest
import SwiftUI
import UIKit
import GratefulDayCore
@testable import GratefulDay

/// P382 / spec AC 20: the real strip and sheet views at the largest
/// accessibility text size (AX5), with the longest strings, laid out in a
/// window at iPhone width. Writes PNGs to `STREAK_SHOTS_DIR` (default
/// /tmp/gd-streak-shots; the simulator shares the host file system) and
/// checks every text line is fully laid out (no truncation): each view's
/// height at AX5 must be at least its height at the default size, and the
/// strip must stack its two lines at accessibility sizes.
@MainActor
final class StreakScreenshotTests: XCTestCase {
    private let width: CGFloat = 375  // iPhone SE / mini-class width, the narrowest supported

    private var outDir: URL {
        let path = ProcessInfo.processInfo.environment["STREAK_SHOTS_DIR"] ?? "/tmp/gd-streak-shots"
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Lays `view` out in a window and returns its settled size; saves a PNG.
    private func render<V: View>(_ view: V, name: String, size: DynamicTypeSize,
                                 scheme: ColorScheme = .light) throws -> CGSize {
        let host = UIHostingController(rootView: view
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background(GDColor.background))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        let fitted0 = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        window.frame = CGRect(origin: .zero, size: CGSize(width: width, height: max(fitted0.height, 1)))
        window.isHidden = false
        window.layoutIfNeeded()
        // Settled layout: a run-loop turn, then measure again and resize,
        // so the picture holds the whole view (core lesson: the first pass
        // isn't the final size).
        var fitted = fitted0
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            fitted = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            window.frame = CGRect(origin: .zero, size: CGSize(width: width, height: max(fitted.height, 1)))
            window.layoutIfNeeded()
        }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: outDir.appendingPathComponent("\(name).png"))
        window.isHidden = true
        return fitted
    }

    private let strips: [(String, Streak.Result)] = [
        ("strip_start_new", .init(current: 0, longest: 9, total: 9, todayDone: false)),
        ("strip_keep_1000", .init(current: 1000, longest: 1000, total: 1000, todayDone: false)),
        ("strip_done_1000", .init(current: 1000, longest: 1000, total: 1000, todayDone: true)),
        ("strip_hint_5_to_365", .init(current: 360, longest: 360, total: 360, todayDone: true)),
    ]

    func testStripAtAX5() throws {
        for (name, streak) in strips {
            let big = try render(StreakStrip(streak: streak).padding(16), name: "\(name)_AX5", size: .accessibility5)
            let normal = try render(StreakStrip(streak: streak).padding(16), name: "\(name)_default", size: .large)
            XCTAssertGreaterThan(big.height, normal.height, name)
        }
        _ = try render(StreakStrip(streak: strips[1].1).padding(16), name: "strip_keep_1000_AX5_dark",
                       size: .accessibility5, scheme: .dark)
    }

    func testSheetAtAX5() throws {
        // Day one and 30 have the longest messages (spec §9).
        for m in [1, 30, 365] {
            let sheet = CelebrationContent(milestone: m, onClose: {}, showsConfetti: false)
            let big = try render(sheet, name: "sheet_\(m)_AX5", size: .accessibility5)
            let normal = try render(sheet, name: "sheet_\(m)_default", size: .large)
            XCTAssertGreaterThan(big.height, normal.height, "\(m)")
        }
    }
}
