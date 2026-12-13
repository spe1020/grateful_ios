import XCTest
import SwiftUI
import UIKit
@testable import GratefulDay

/// Chief P58/P59: text colours must reach WCAG AA (4.5:1) on every surface
/// they're drawn on, in light and dark mode. Arithmetic on the real tokens,
/// so it doesn't depend on what an audit screenshot happens to sample.
final class ColorContrastTests: XCTestCase {
    private let texts: [(String, Color)] = [
        ("mutedForeground", GDColor.mutedForeground),
        ("foreground", GDColor.foreground),
    ]
    private let surfaces: [(String, Color)] = [
        ("background", GDColor.background),
        ("secondary", GDColor.secondary),
        ("card", GDColor.card),
    ]

    func testTextColoursReachAAOnEverySurface() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for (textName, text) in texts {
                for (surfaceName, surface) in surfaces {
                    let ratio = Self.contrast(text, surface, traits)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5,
                        "\(textName) on \(surfaceName), \(style == .dark ? "dark" : "light"): \(String(format: "%.2f", ratio)):1")
                }
            }
        }
    }

    /// P361 pin: the Today editor's placeholder is `GDColor.mutedForeground`
    /// text (TodayView, `today.placeholder`) on the editor's `GDColor.card`
    /// fill. The UI audit's contrast skip for that placeholder relies on
    /// this pair reaching AA, so a colour change that breaks it fails here,
    /// whatever the audit samples.
    func testPlaceholderColoursReachAA() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let ratio = Self.contrast(GDColor.mutedForeground, GDColor.card, UITraitCollection(userInterfaceStyle: style))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "placeholder, \(style == .dark ? "dark" : "light"): \(String(format: "%.2f", ratio)):1")
        }
        // Light mode is what CI audits: 5.68:1 from the tokens, 5.71:1
        // measured from run 48192578112's crop.
        XCTAssertEqual(Self.contrast(GDColor.mutedForeground, GDColor.card, UITraitCollection(userInterfaceStyle: .light)), 5.68, accuracy: 0.02)
    }

    /// P412 pin: the "You also wrote today under another account." row is
    /// `GDColor.foreground` text (TodayView, `today.otherAccount`) on
    /// `GDColor.background`. The UI audit can set aside a contrast report
    /// for that row while Today moves (P415) because this pair reaches AA, so
    /// a token change that breaks it fails here.
    func testOtherAccountRowColoursReachAA() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let ratio = Self.contrast(GDColor.foreground, GDColor.background, UITraitCollection(userInterfaceStyle: style))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "other-account row, \(style == .dark ? "dark" : "light"): \(String(format: "%.2f", ratio)):1")
        }
        // Light mode is what CI audits: 12.25:1 measured from the crops of
        // runs 49053153875 and 49053278224.
        XCTAssertEqual(Self.contrast(GDColor.foreground, GDColor.background, UITraitCollection(userInterfaceStyle: .light)), 12.25, accuracy: 0.1)
    }

    /// Every text colour on Today, on the surface it's drawn on. Translucent
    /// colours are composited first: `surfaces` is bottom to top.
    func testTodayTextReachesAAOnItsSurface() {
        let onCard = [GDColor.todayCard]
        let onInset = [GDColor.todayCard, GDColor.inset]
        let onStreak = [GDColor.background, GDColor.streakDone]
        let onPendingStreak = [GDColor.background, GDColor.streakPending]
        let pairs: [(String, Color, [Color])] = [
            ("date", GDColor.foreground, [GDColor.background]),
            ("Day N", GDColor.accentText, [GDColor.background]),
            ("of 365", GDColor.dayLineText, [GDColor.background]),
            ("streak, done", GDColor.foreground, onStreak),
            ("streak, pending", GDColor.mutedForeground, onPendingStreak),
            ("days to 200", GDColor.streakSecondary, onStreak),
            ("write today", GDColor.streakSecondary, onPendingStreak),
            ("eyebrow, Reflect button and chip", GDColor.accentText, onCard),
            ("passage and affirmation", GDColor.foreground, onCard),
            ("reading", GDColor.bodyText, onCard),
            ("author", GDColor.authorText, onCard),
            ("metadata and citation", GDColor.metadataText, onCard),
            ("Carry it with you", GDColor.metadataText, onInset),
            ("question", GDColor.foreground, onInset),
            ("editor text", GDColor.foreground, [GDColor.card]),
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for (name, text, surfaces) in pairs {
                let ratio = Self.contrast(text, over: surfaces, traits)
                print("TODAY-CONTRAST \(style == .dark ? "dark" : "light") \(name) \(String(format: "%.2f", ratio))")
                XCTAssertGreaterThanOrEqual(ratio, 4.5,
                    "\(name), \(style == .dark ? "dark" : "light"): \(String(format: "%.2f", ratio)):1")
            }
        }
    }

    /// The active page dot is a control's state, so it needs 3:1. The
    /// inactive dots are decorative and have no floor.
    func testActivePageDotReachesNonTextContrast() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(Self.contrast(GDColor.dotActive, over: [GDColor.todayCard], UITraitCollection(userInterfaceStyle: style)), 3)
        }
    }

    /// Contrast of `text` over the stack of `surfaces`, bottom first.
    static func contrast(_ text: Color, over surfaces: [Color], _ traits: UITraitCollection) -> Double {
        let surface = surfaces.dropFirst().reduce(surfaces[0]) { composite($1, over: $0, traits) }
        return contrast(composite(text, over: surface, traits), surface, traits)
    }

    /// `top` drawn over an opaque `bottom`.
    static func composite(_ top: Color, over bottom: Color, _ traits: UITraitCollection) -> Color {
        func parts(_ c: Color) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        let t = parts(top), b = parts(bottom)
        func mix(_ i: Int) -> CGFloat { t[i] * t[3] + b[i] * (1 - t[3]) }
        return Color(uiColor: UIColor(red: mix(0), green: mix(1), blue: mix(2), alpha: 1))
    }

    /// WCAG 2 contrast ratio between two resolved colours.
    static func contrast(_ a: Color, _ b: Color, _ traits: UITraitCollection) -> Double {
        let la = luminance(a, traits), lb = luminance(b, traits)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// WCAG 2 relative luminance of `color` in the given trait environment.
    static func luminance(_ color: Color, _ traits: UITraitCollection) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &alpha)
        func linear(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}
