import SwiftUI
import UIKit

// Grateful Day design foundation. Colours are the web app's palette
// (gratefulday `src/index.css`, :root and .dark), so both apps look like one
// product. Every colour adapts to Dark Mode; every font is a system text
// style, so it follows Dynamic Type.

enum GDColor {
    // Dark mode is layered (Seth, 5dabbb8e): a near-black background, raised
    // card surfaces, and insets inside them. Light mode keeps web's palette:
    // where a Today token has no light counterpart, its light value is the
    // colour that element already had.
    static let background = dynamic(light: hsl(30, 40, 98), dark: hex(0x141110))
    /// Primary text.
    static let foreground = dynamic(light: hsl(20, 10, 20), dark: hex(0xF7F1EA))
    static let card = dynamic(light: hsl(0, 0, 100), dark: hex(0x2A241F))
    static let secondary = dynamic(light: (35, 100, 94), dark: (25, 20, 20))
    static let mutedForeground = dynamic(light: (25, 15, 40), dark: (30, 15, 65))
    static let border = dynamic(light: hsl(30, 25, 88), dark: hex(0xFFF0DC, alpha: 0.08))
    /// Web `--primary` in light mode. For tints and icons only there: it is
    /// too light for body text on the background. Accent text uses `accentText`.
    static let accent = dynamic(light: hsl(25, 95, 53), dark: hex(0xE8955A))

    // MARK: Today surfaces

    /// The Today card: cream in light mode, the raised card surface in dark.
    static let todayCard = dynamic(light: hsl(35, 100, 94), dark: hex(0x2A241F))
    /// 1 pt card edge. Light mode's cream card has none.
    static let todayCardBorder = dynamic(light: .clear, dark: hex(0xFFF0DC, alpha: 0.08))
    /// The light line just inside a card's top edge (dark only).
    static let cardHighlight = dynamic(light: .clear, dark: hex(0xFFF0DC, alpha: 0.06))
    static let cardShadow = dynamic(light: .clear, dark: UIColor.black.withAlphaComponent(0.35))
    /// The "Carry it with you" panel inside the Today card.
    static let inset = dynamic(light: hsl(30, 40, 98), dark: hex(0x1E1916))
    static let insetBorder = dynamic(light: hsl(30, 25, 88), dark: hex(0xFFF0DC, alpha: 0.06))

    // MARK: Streak bar

    /// Today written / not written yet: the same tint in dark mode, the two
    /// existing fills in light mode.
    static let streakDone = dynamic(light: hsl(35, 100, 94), dark: hex(0xE8955A, alpha: 0.12))
    static let streakPending = dynamic(light: hsl(0, 0, 100), dark: hex(0xE8955A, alpha: 0.12))
    static let streakBorder = dynamic(light: hsl(30, 25, 88), dark: hex(0xE8955A, alpha: 0.30))
    /// "25 days to 200".
    static let streakSecondary = dynamic(light: hsl(25, 15, 40), dark: hex(0xF7F1EA, alpha: 0.68))

    // MARK: Today text

    /// Accent-coloured text and control outlines. The accent fails AA as text
    /// on light surfaces, so light mode uses the foreground colour.
    static let accentText = dynamic(light: hsl(20, 10, 20), dark: hex(0xE8955A))
    /// The reading.
    static let bodyText = dynamic(light: hsl(20, 10, 20), dark: hex(0xE6DED5))
    /// The author line.
    static let authorText = dynamic(light: hsl(20, 10, 20), dark: hex(0xF7F1EA, alpha: 0.85))
    /// Translation, chapter and citation lines, and the "Carry it with you" label.
    static let metadataText = dynamic(light: hsl(20, 10, 20), dark: hex(0xF7F1EA, alpha: 0.58))
    /// "of 365" in the day-of-year line.
    static let dayLineText = dynamic(light: hsl(25, 15, 40), dark: hex(0xF7F1EA, alpha: 0.62))

    // MARK: Page dots

    static let dotActive = accentText
    /// Decorative in dark mode (2.2:1 on the card): the active dot's width
    /// and colour, and the VoiceOver value, carry the state.
    static let dotInactive = dynamic(light: hsl(25, 15, 40), dark: hex(0xF7F1EA, alpha: 0.25))

    /// An sRGB hex colour, as written in the design spec.
    static func hex(_ rgb: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    static func hsl(_ h: Double, _ s: Double, _ l: Double) -> UIColor { uiColor((h, s, l)) }

    static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// HSL triples (degrees, percent, percent), as written in the web CSS.
    typealias HSL = (h: Double, s: Double, l: Double)

    static func dynamic(light: HSL, dark: HSL) -> Color {
        dynamic(light: uiColor(light), dark: uiColor(dark))
    }

    static func uiColor(_ hsl: HSL) -> UIColor {
        let (r, g, b) = rgb(hsl)
        return UIColor(red: r, green: g, blue: b, alpha: 1)
    }

    /// Standard HSL → RGB, components in 0...1.
    static func rgb(_ hsl: HSL) -> (Double, Double, Double) {
        let s = hsl.s / 100, l = hsl.l / 100
        let c = (1 - abs(2 * l - 1)) * s
        let hp = hsl.h.truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case ..<1: (r1, g1, b1) = (c, x, 0)
        case ..<2: (r1, g1, b1) = (x, c, 0)
        case ..<3: (r1, g1, b1) = (0, c, x)
        case ..<4: (r1, g1, b1) = (0, x, c)
        case ..<5: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        let m = l - c / 2
        return (r1 + m, g1 + m, b1 + m)
    }
}

/// Type scale: system text styles only, so Dynamic Type applies everywhere.
enum GDFont {
    static let dateTitle = Font.system(.largeTitle, design: .serif).weight(.semibold)
    static let sectionLabel = Font.subheadline.weight(.medium)
    static let body = Font.body
    static let wisdomPassage = Font.system(.title3, design: .serif)
    /// Eyebrow labels: `.caption2` is 11 pt at the default text size.
    static let eyebrow = Font.caption2.weight(.semibold)
    /// The day-of-year line: `.footnote` is 13 pt at the default text size.
    static let dayLine = Font.footnote.weight(.medium)
    static let dayLineStrong = Font.footnote.weight(.semibold)
    static let streakMain = Font.subheadline.weight(.semibold)
    static let button = Font.subheadline.weight(.semibold)
    static let chip = Font.caption.weight(.medium)
}

/// Serif sizes with no matching system text style. Each scales with Dynamic
/// Type along the named style's curve.
enum GDDisplayType {
    /// "Carry it with you": the question, 18 pt.
    case question
    /// Daily Affirmation, 26 pt.
    case affirmation

    var size: CGFloat { self == .question ? 18 : 26 }
    var textStyle: Font.TextStyle { self == .question ? .body : .title }
}

private struct DisplayFont: ViewModifier {
    @ScaledMetric private var size: CGFloat

    init(_ type: GDDisplayType) {
        _size = ScaledMetric(wrappedValue: type.size, relativeTo: type.textStyle)
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, design: .serif))
    }
}

/// An uppercase label above a section. VoiceOver reads `label` as written,
/// not in capitals.
struct Eyebrow: View {
    let label: String
    var color = GDColor.accentText
    /// 0.12 em at 11 pt.
    @ScaledMetric(relativeTo: .caption2) private var tracking = GDSize.eyebrowTracking

    init(_ label: String, color: Color = GDColor.accentText) {
        self.label = label
        self.color = color
    }

    var body: some View {
        Text(label)
            .font(GDFont.eyebrow)
            .tracking(tracking)
            .textCase(.uppercase)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(label)
    }
}

/// A raised card: fill, 1 pt border, the light line inside its top edge, and
/// a soft shadow. In light mode only the fill and the given border show.
private struct CardSurface: ViewModifier {
    let fill: Color
    let border: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous)
        content
            .background(shape.fill(fill)
                .shadow(color: GDColor.cardShadow, radius: GDSize.cardShadowRadius, y: GDSize.cardShadowOffset))
            .overlay {
                // Fades out below the corners, so only the top edge is lit.
                shape.inset(by: GDSize.hairline)
                    .strokeBorder(LinearGradient(colors: [GDColor.cardHighlight, .clear], startPoint: .top,
                                                 endPoint: UnitPoint(x: 0.5, y: 0.15)), lineWidth: GDSize.hairline)
                    .allowsHitTesting(false)
            }
            .overlay(shape.strokeBorder(border, lineWidth: GDSize.hairline).allowsHitTesting(false))
    }
}

extension View {
    func displayFont(_ type: GDDisplayType) -> some View { modifier(DisplayFont(type)) }

    func cardSurface(fill: Color, border: Color) -> some View { modifier(CardSurface(fill: fill, border: border)) }
}

/// Spacing scale (points).
enum GDSpacing {
    /// The date and the day-of-year line under it.
    static let dayLineGap: CGFloat = 4
    static let small: CGFloat = 8
    /// Above Today's date. Smaller than `large` to make room for the
    /// day-of-year line, so the card starts where it did.
    static let todayTop: CGFloat = 4
    static let medium: CGFloat = 16
    static let large: CGFloat = 24
    /// Space under a tab's scrolling content so its last line can rise
    /// above the floating tab bar (P59).
    static let tabBarClearance: CGFloat = 96
    static let insetVertical: CGFloat = 14
    static let insetHorizontal: CGFloat = 16
    /// Above and below the affirmation, so a one-line page still breathes.
    static let affirmationVertical: CGFloat = 32
    static let chipVertical: CGFloat = 3
    static let chipHorizontal: CGFloat = 10
    static let buttonHorizontal: CGFloat = 20
}

enum GDRadius {
    /// Web `--radius: 1rem`.
    static let card: CGFloat = 16
    static let inset: CGFloat = 16
}

/// Fixed drawing sizes (points). Nothing here holds text.
enum GDSize {
    /// Borders and outlines.
    static let hairline: CGFloat = 1
    static let minTapTarget: CGFloat = 44
    static let eyebrowTracking: CGFloat = 1.32
    /// SwiftUI's radius is half a design tool's blur: 24 pt blur.
    static let cardShadowRadius: CGFloat = 12
    static let cardShadowOffset: CGFloat = 8
    static let dot: CGFloat = 6
    /// The sun on the Gratitude widget.
    static let widgetSymbol: CGFloat = 20
    static let dotActiveWidth: CGFloat = 18
}
