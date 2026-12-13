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
        // The first one that fits wins.
        ViewThatFits(in: .vertical) {
            ForEach(GratitudeWidgetType.candidates(scaledSize: scaledSize, largest: largest,
                                                   isAccessibilitySize: dynamicTypeSize.isAccessibilitySize), id: \.self) {
                GratitudeWidgetContent(size: $0.size, showsSun: $0.showsSun,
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
    /// Decorative: it gives its space to the words when they need it.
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

    struct Candidate: Hashable {
        let size: CGFloat
        let showsSun: Bool
    }

    /// What to try, in order: the biggest words first, and at each size with
    /// the sun before without it. So the sun shows only when the words can't
    /// be bigger without it, and never at accessibility sizes.
    ///
    /// Whole points only, one at a time: every text setting then picks from
    /// the same sizes, so a bigger setting can't end up with smaller words.
    static func candidates(scaledSize: CGFloat, largest: CGFloat, isAccessibilitySize: Bool) -> [Candidate] {
        let start = min(scaledSize, largest).rounded(.down)
        return stride(from: start, through: min(start, smallest), by: -1).flatMap { size in
            (isAccessibilitySize ? [false] : [true, false]).map { Candidate(size: size, showsSun: $0) }
        }
    }
}
