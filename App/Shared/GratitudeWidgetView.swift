import SwiftUI
import WidgetKit

/// The Gratitude widget (UX spec §3): the sun from the Today tab and the
/// question. The question is never cut off, at any text size.
///
/// In `App/Shared` so the app's tests can lay it out; an extension can't be
/// imported by tests.
struct GratitudeWidgetView: View {
    /// iOS removes the background in StandBy and the tinted and clear styles.
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric private var scaledSize: CGFloat
    private let largest: CGFloat

    init(family: WidgetFamily) {
        let type = GratitudeWidgetType(family)
        _scaledSize = ScaledMetric(wrappedValue: type.size, relativeTo: .title3)
        largest = type.largest
    }

    var body: some View {
        // The biggest size that fits wins.
        ViewThatFits(in: .vertical) {
            ForEach(GratitudeWidgetType.steps(from: min(scaledSize, largest)), id: \.self) { size in
                GratitudeWidgetContent(size: size, showsSun: !dynamicTypeSize.isAccessibilitySize,
                                       textColor: showsBackground ? GDColor.foreground : .primary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(GDColor.todayCard, for: .widget)
        // Fixed words, so they also show where iOS would draw a blank
        // placeholder, such as before the first unlock after a restart.
        .unredacted()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GratitudeQuestion.text)
    }
}

/// The question at one size, at its full height.
struct GratitudeWidgetContent: View {
    let size: CGFloat
    /// Decorative: it gives its space to the words at accessibility sizes.
    let showsSun: Bool
    var textColor = GDColor.foreground

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            if showsSun {
                Image(systemName: "sun.max")
                    .font(.system(size: GDSize.widgetSymbol))
                    .foregroundStyle(GDColor.accent)
                    .widgetAccentable()
            }
            Text(GratitudeQuestion.text)
                .font(.system(size: size, design: .serif))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The question's type sizes, in points.
struct GratitudeWidgetType {
    /// At the default text size.
    let size: CGFloat
    /// The most Dynamic Type can grow it to. Above this, "grateful" is wider
    /// than the smallest widget and would break inside the word.
    let largest: CGFloat

    init(_ family: WidgetFamily) {
        self = family == .systemMedium ? Self(size: 26, largest: 44) : Self(size: 20, largest: 26)
    }

    private init(size: CGFloat, largest: CGFloat) {
        self.size = size
        self.largest = largest
    }

    static let smallest: CGFloat = 15

    /// `start`, then 2 pt smaller each time, down to 15 pt.
    static func steps(from start: CGFloat) -> [CGFloat] {
        guard start > smallest else { return [start] }
        return Array(stride(from: start, to: smallest, by: -2)) + [smallest]
    }
}
