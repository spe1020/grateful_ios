import SwiftUI
import UIKit
import WidgetKit

/// The Daily Affirmation and Daily Wisdom widgets (UX spec §3): the label,
/// the words and, for Wisdom, the author. Without content, the gratitude
/// question. The whole widget is one link and one VoiceOver element.
struct ReadingWidgetView: View {
    let reading: WidgetReading?
    let family: WidgetFamily

    var body: some View {
        if let reading {
            ReadingWidgetBody(reading: reading, family: family)
                .widgetURL(reading.kind.link.url)
        } else {
            GratitudeWidgetView(family: family)
                .widgetURL(TodayLink.gratitude.url)
        }
    }
}

private struct ReadingWidgetBody: View {
    let reading: WidgetReading
    /// iOS removes the background in StandBy, and draws its own in the tinted
    /// and clear styles. The words then use the system's color at full
    /// strength, so the author stays as readable as the passage.
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.widgetRenderingMode) private var renderingMode
    @ScaledMetric private var scaledSize: CGFloat

    init(reading: WidgetReading, family: WidgetFamily) {
        self.reading = reading
        _scaledSize = ScaledMetric(wrappedValue: ReadingWidgetFit.size(reading.kind, family), relativeTo: .title3)
    }

    var body: some View {
        GeometryReader { area in
            // The first one that fits wins.
            ViewThatFits(in: .vertical) {
                ForEach(ReadingWidgetFit.choices(reading, scaledSize: scaledSize, width: area.size.width), id: \.self) {
                    ReadingWidgetContent(choice: $0, label: reading.kind.label, author: reading.author,
                                         onBackground: showsBackground && renderingMode == .fullColor)
                }
            }
            .frame(width: area.size.width, height: area.size.height, alignment: .leading)
        }
        .containerBackground(GDColor.todayCard, for: .widget)
        // Bundled words, the same for everyone: nothing private to hide.
        .unredacted()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.spoken)
    }
}

/// One way to lay the words out, at its full height.
struct ReadingWidgetContent: View {
    let choice: ReadingWidgetFit.Choice
    let label: String
    let author: String?
    var onBackground = true

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            if choice.showsLabel {
                Text(label)
                    .font(.system(size: choice.labelSize, weight: .semibold))
                    .tracking(choice.labelSize * ReadingWidgetFit.labelTracking)
                    .textCase(.uppercase)
                    .lineLimit(1)
                    .foregroundStyle(onBackground ? GDColor.accentText : .primary)
                    .widgetAccentable()
            }
            Text(choice.text)
                .font(.system(size: choice.size, design: .serif))
                .foregroundStyle(onBackground ? GDColor.foreground : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if let author {
                Text(author)
                    .font(.system(size: choice.authorSize, weight: .medium))
                    .foregroundStyle(onBackground ? GDColor.authorText : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// How the words fit: as large as they can be, then without the label, then
/// cut at a word with "…". The author always stays (UX spec §3).
enum ReadingWidgetFit {
    static let smallest: CGFloat = 15
    /// No text setting grows the words past this.
    static let largest: CGFloat = 44

    /// The words' size at the default text size.
    static func size(_ kind: WidgetReading.Kind, _ family: WidgetFamily) -> CGFloat {
        kind == .affirmation && family == .systemMedium ? 26 : 20
    }

    struct Choice: Hashable {
        let text: String
        let size: CGFloat
        let showsLabel: Bool
        /// The largest label that fits the widget's width.
        var labelLimit: CGFloat = 16

        /// The label and author follow the words' size, not the text setting
        /// directly. Otherwise a bigger setting would grow them, take room
        /// from the words and make those smaller.
        var labelSize: CGFloat { min(max(size * 0.55, ReadingWidgetFit.smallestLabel), labelLimit) }
        var authorSize: CGFloat { min(max(size * 0.7, 13), 18) }
    }

    /// What to try, in order. Whole points only, so every text setting picks
    /// from the same sizes and a bigger one never shows smaller words.
    static func choices(_ reading: WidgetReading, scaledSize: CGFloat, width: CGFloat) -> [Choice] {
        let start = min(scaledSize, largest).rounded(.down)
        // A word wider than the widget would break in the middle. Only a few
        // affirmations on the smallest phones need to go below 15 pt for that.
        var end = min(start, smallest)
        while end > 11, widestWord(reading.text, size: end) > width { end -= 1 }
        let sizes = stride(from: start, through: end, by: -1)
            .filter { $0 == end || widestWord(reading.text, size: $0) <= width }
        let limit = labelLimit(reading.kind.label, width: width)
        let whole = (limit == nil ? [false] : [true, false]).flatMap { label in
            sizes.map { Choice(text: reading.text, size: $0, showsLabel: label, labelLimit: limit ?? 0) }
        }
        return whole + cuts(reading.text).map { Choice(text: $0, size: end, showsLabel: false, labelLimit: limit ?? 0) }
    }

    /// The text cut after each word, longest first, ending in "…".
    static func cuts(_ text: String) -> [String] {
        let words = text.split(separator: " ")
        return (1..<max(words.count, 1)).reversed().map { count in
            var kept = words.prefix(count).joined(separator: " ")
            while let last = kept.last, ".,;:—–-…".contains(last) { kept.removeLast() }
            return kept + "…"
        }
    }

    static let labelTracking: CGFloat = 0.06

    static let smallestLabel: CGFloat = 11

    /// The largest size up to 16 pt at which the whole label fits on one
    /// line. Nil below 11 pt: the label is then left out (Prep, 60520a82).
    static func labelLimit(_ label: String, width: CGFloat) -> CGFloat? {
        stride(from: 16, through: smallestLabel, by: -0.5).first { labelWidth(label, size: $0) <= width }
    }

    static func labelWidth(_ label: String, size: CGFloat) -> CGFloat {
        (label.uppercased() as NSString).size(withAttributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold), .kern: size * labelTracking,
        ]).width.rounded(.up)
    }

    static func widestWord(_ text: String, size: CGFloat) -> CGFloat {
        let base = UIFont.systemFont(ofSize: size)
        let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        return text.split(separator: " ")
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
            .max() ?? 0
    }
}
