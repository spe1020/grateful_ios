import XCTest
import SwiftUI
import UIKit
import WidgetKit
import DailyContent
@testable import GratefulDay

/// The Daily Affirmation and Daily Wisdom widgets: the same words as Today
/// (UX spec AC 2, 3; Audit E4), the fallback (AC 11), and layout of every
/// item (AC 5, 6).
@MainActor
final class ReadingWidgetTests: XCTestCase {
    // MARK: Same words as Today

    /// What Today's card shows at `moment`: `TodayView.cardPages` builds its
    /// pages from these two calls on this day.
    private func today(_ kind: WidgetReading.Kind, at moment: Date, _ zone: TimeZone) throws -> (text: String, author: String?) {
        let day = JournalDay(containing: moment, timeZone: zone)
        switch kind {
        case .affirmation: return (try XCTUnwrap(DailyAffirmation.text(for: day)), nil)
        case .wisdom:
            let item = try XCTUnwrap(DailyWisdom.item(for: day))
            return (item.text, item.author)
        }
    }

    /// Every entry of every timeline through 2028, in zones with different
    /// midnights and daylight saving, at its first and its last second.
    func testEveryTimelineEntryShowsWhatTodayShowsThrough2028() throws {
        let iso = ISO8601DateFormatter()
        for id in ["America/New_York", "Africa/Cairo", "Pacific/Chatham", "Pacific/Kiritimati", "UTC"] {
            let zone = try XCTUnwrap(TimeZone(identifier: id))
            for kind in WidgetReading.Kind.allCases {
                var now = try XCTUnwrap(iso.date(from: "2026-12-13T09:41:00Z"))
                let end = try XCTUnwrap(iso.date(from: "2029-01-02T00:00:00Z"))
                var checked = 0
                while now < end {
                    let entries = WidgetReadingDay.all(kind, on: WidgetDaySchedule.days(from: now, timeZone: zone))
                    for (index, entry) in entries.enumerated() {
                        let last = index + 1 < entries.count ? entries[index + 1].date.addingTimeInterval(-1) : entry.date
                        let reading = try XCTUnwrap(entry.reading, "\(id) \(entry.dateString)")
                        XCTAssertEqual(reading.kind, kind)
                        for moment in [entry.date, last] {
                            let shown = try today(kind, at: moment, zone)
                            XCTAssertEqual(reading.text, shown.text, "\(id) \(moment)")
                            XCTAssertEqual(reading.author, shown.author, "\(id) \(moment)")
                        }
                        checked += 1
                    }
                    now = entries[entries.count - 1].date
                }
                XCTAssertGreaterThan(checked, 740)
            }
        }
    }

    func testLabelsMatchTodaysCard() {
        XCTAssertEqual(WidgetReading.Kind.affirmation.label, TodayCardCopy.affirmationLabel)
        XCTAssertEqual(WidgetReading.Kind.wisdom.label, TodayCardCopy.wisdomLabel)
        XCTAssertEqual(WidgetReading.Kind.affirmation.link, .affirmation)
        XCTAssertEqual(WidgetReading.Kind.wisdom.link, .wisdom)
    }

    /// VoiceOver: label, full text, author.
    func testVoiceOverReadsEverything() {
        XCTAssertEqual(WidgetReading(kind: .wisdom, text: "Wait.", author: "Baltasar Gracián").spoken,
                       "Daily Wisdom. Wait. Baltasar Gracián")
        XCTAssertEqual(WidgetReading(kind: .affirmation, text: "I am enough.", author: nil).spoken,
                       "Daily Affirmation. I am enough.")
    }

    // MARK: Fallback

    /// Content that can't load leaves no words, and the widget then draws
    /// exactly what the Gratitude widget draws.
    func testWithoutContentTheGratitudeQuestionShows() throws {
        for kind in WidgetReading.Kind.allCases {
            let entries = WidgetReadingDay.all(kind, load: { _, _ in nil })
            XCTAssertEqual(entries.count, WidgetDaySchedule.dayCount)
            XCTAssertTrue(entries.allSatisfy { $0.reading == nil })
        }
        for (name, family, size) in Self.sizes {
            let fallback = try image(ReadingWidgetView(reading: nil, family: family), size, .large, .light)
            XCTAssertEqual(fallback, try image(GratitudeWidgetView(family: family), size, .large, .light), name)
            let reading = WidgetReading(kind: .affirmation, text: "I am enough.", author: nil)
            XCTAssertNotEqual(fallback, try image(ReadingWidgetView(reading: reading, family: family), size, .large, .light), name)
        }
    }

    // MARK: Cutting

    func testCutsEndAtAWordAndChangeNothingElse() {
        XCTAssertEqual(ReadingWidgetFit.cuts("One, two; three. Four"), ["One, two; three…", "One, two…", "One…"])
        XCTAssertEqual(ReadingWidgetFit.cuts("Wait."), [], "one word is never cut")
        for item in Self.wisdom {
            let words = item.text.split(separator: " ")
            for (index, cut) in ReadingWidgetFit.cuts(item.text).enumerated() {
                XCTAssertTrue(cut.hasSuffix("…"))
                XCTAssertTrue(item.text.hasPrefix(cut.dropLast()), "\(item.id): \(cut)")
                XCTAssertEqual(cut.split(separator: " ").count, words.count - 1 - index, "\(item.id): whole words only")
            }
        }
    }

    /// Larger first, the label goes before any word does, and cuts come last.
    func testOrderOfChoices() {
        typealias C = ReadingWidgetFit.Choice
        let reading = WidgetReading(kind: .wisdom, text: "Be still now.", author: "A")
        XCTAssertEqual(ReadingWidgetFit.choices(reading, scaledSize: 17.4, width: 300), [
            C(text: "Be still now.", size: 17, showsLabel: true), C(text: "Be still now.", size: 16, showsLabel: true),
            C(text: "Be still now.", size: 15, showsLabel: true),
            C(text: "Be still now.", size: 17, showsLabel: false), C(text: "Be still now.", size: 16, showsLabel: false),
            C(text: "Be still now.", size: 15, showsLabel: false),
            C(text: "Be still…", size: 15, showsLabel: false), C(text: "Be…", size: 15, showsLabel: false),
        ])
        XCTAssertEqual(ReadingWidgetFit.choices(reading, scaledSize: 14, width: 300).first?.size, 14,
                       "smaller text settings aren't raised to 15")
    }

    /// A long word makes the text a little smaller instead of breaking or
    /// being cut.
    func testALongWordGoesBelow15PointsToStayWhole() throws {
        let reading = WidgetReading(kind: .affirmation, text: "I let my laughter be unapologetically loud.", author: nil)
        let first = try XCTUnwrap(ReadingWidgetFit.choices(reading, scaledSize: 20, width: 109).first)
        XCTAssertEqual(first.text, reading.text)
        XCTAssertLessThan(first.size, 15)
        XCTAssertGreaterThanOrEqual(first.size, 13)
        XCTAssertLessThanOrEqual(ReadingWidgetFit.widestWord(reading.text, size: first.size), 109)
    }

    /// The label is never cut or smaller than 11 pt. "DAILY AFFIRMATION"
    /// doesn't fit a small widget on the SE or with Display Zoom, so it's
    /// left out there; VoiceOver still says it.
    func testTheLabelFitsOnOneLine() throws {
        for kind in WidgetReading.Kind.allCases {
            let reading = WidgetReading(kind: kind, text: "Wait.", author: nil)
            for (name, family, size) in sizes(kind) {
                for type in [DynamicTypeSize.large, .accessibility5] {
                    let choice = try XCTUnwrap(shown(reading, family, size, type))
                    let width = size.width - 2 * Self.margin
                    let fitsLabel = !(family == .systemSmall && size.width < 158)
                    XCTAssertEqual(choice.showsLabel, fitsLabel, "\(name) \(type)")
                    XCTAssertTrue(reading.spoken.hasPrefix(kind.label))
                    guard fitsLabel else { continue }
                    XCTAssertGreaterThanOrEqual(choice.labelSize, 11, "\(name) \(type)")
                    // What SwiftUI really needs, not only our own measurement.
                    measurer.rootView = AnyView(Text(kind.label).font(.system(size: choice.labelSize, weight: .semibold))
                        .tracking(choice.labelSize * ReadingWidgetFit.labelTracking).textCase(.uppercase).fixedSize())
                    let needed = measurer.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
                    XCTAssertLessThanOrEqual(needed, width, "\(name) \(type)")
                }
            }
        }
    }

    // MARK: Layout of every item

    /// Widget sizes in points: a 375 pt phone with Display Zoom on, the SE,
    /// a 390 pt phone, and the largest phones.
    private static let sizes: [(name: String, family: WidgetFamily, size: CGSize)] = [
        ("small-zoomed", .systemSmall, CGSize(width: 141, height: 141)),
        ("small-SE", .systemSmall, CGSize(width: 148, height: 148)),
        ("small-390", .systemSmall, CGSize(width: 158, height: 158)),
        ("small-max", .systemSmall, CGSize(width: 170, height: 170)),
        ("medium-zoomed", .systemMedium, CGSize(width: 292, height: 141)),
        ("medium-SE", .systemMedium, CGSize(width: 321, height: 148)),
        ("medium-390", .systemMedium, CGSize(width: 338, height: 158)),
        ("medium-max", .systemMedium, CGSize(width: 364, height: 170)),
    ]
    /// iOS's default widget margin.
    private static let margin: CGFloat = 16
    private static let wisdom: [WisdomItem] = DailyWisdom.library.map { $0.items.values.sorted { $0.id < $1.id } } ?? []

    private func readings(_ kind: WidgetReading.Kind) throws -> [WidgetReading] {
        switch kind {
        case .affirmation:
            return try XCTUnwrap(DailyAffirmation.library).items.map { WidgetReading(kind: kind, text: $0, author: nil) }
        case .wisdom:
            return Self.wisdom.map { WidgetReading(kind: kind, text: $0.text, author: $0.author) }
        }
    }

    /// The sizes each widget is offered in.
    private func sizes(_ kind: WidgetReading.Kind) -> [(name: String, family: WidgetFamily, size: CGSize)] {
        Self.sizes.filter { kind == .affirmation || $0.family == .systemMedium }
    }

    private let measurer = UIHostingController(rootView: AnyView(EmptyView()))

    private func fits(_ choice: ReadingWidgetFit.Choice, _ reading: WidgetReading, _ size: CGSize) -> Bool {
        measurer.safeAreaRegions = []
        measurer.rootView = AnyView(ReadingWidgetContent(choice: choice, label: reading.kind.label, author: reading.author))
        let width = size.width - 2 * Self.margin
        return measurer.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height <= size.height - 2 * Self.margin
    }

    /// What the widget shows: the first choice that fits, as its
    /// `ViewThatFits` picks. Nil if none does.
    private func shown(_ reading: WidgetReading, _ family: WidgetFamily, _ size: CGSize, _ type: DynamicTypeSize) -> ReadingWidgetFit.Choice? {
        let scaled = UIFontMetrics(forTextStyle: .title3).scaledValue(
            for: ReadingWidgetFit.size(reading.kind, family),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type)))
        return ReadingWidgetFit.choices(reading, scaledSize: scaled, width: size.width - 2 * Self.margin)
            .first { fits($0, reading, size) }
    }

    /// Every affirmation and passage, in every size it's offered in, at the
    /// default and the largest text: something always fits, so nothing is
    /// clipped. Prints the share shown in full.
    func testEveryItemFitsAtEverySize() throws {
        for kind in WidgetReading.Kind.allCases {
            let all = try readings(kind)
            XCTAssertGreaterThan(all.count, 300)
            for (name, family, size) in sizes(kind) {
                for type in [DynamicTypeSize.large, .accessibility5] {
                    var whole = 0, unlabelled = 0, total = 0
                    for reading in all {
                        let choice = try XCTUnwrap(shown(reading, family, size, type), "\(name) \(type): \(reading.text)")
                        if choice.text == reading.text { whole += 1 }
                        if !choice.showsLabel { unlabelled += 1 }
                        total += 1
                        XCTAssertLessThanOrEqual(ReadingWidgetFit.widestWord(choice.text, size: choice.size), size.width - 2 * Self.margin,
                                                 "\(name) \(type): a word breaks in \(choice.text)")
                    }
                    print("READING-FIT \(kind) \(name) \(type) full \(whole)/\(total) = \(String(format: "%.1f", 100 * Double(whole) / Double(total)))%, without label \(unlabelled)")
                }
            }
        }
    }

    /// Prep's rule for Gratitude, applied here too: a bigger text setting
    /// never shows smaller or fewer words. Every 15th item and the longest.
    func testWordsNeverShrinkAsTextGrows() throws {
        for kind in WidgetReading.Kind.allCases {
            let all = try readings(kind).sorted { $0.text.count < $1.text.count }
            let sample = all.enumerated().filter { $0.offset % 15 == 0 || $0.offset >= all.count - 3 }.map(\.element)
            for (name, family, size) in sizes(kind) {
                for reading in sample {
                    var size0: CGFloat = 0, length = 0
                    for type in DynamicTypeSize.allCases.sorted() {
                        let choice = try XCTUnwrap(shown(reading, family, size, type))
                        // Below the default setting the words may be whole only
                        // because they're smaller than 15 pt.
                        if type >= .large {
                            XCTAssertGreaterThanOrEqual(choice.size, size0, "\(name) \(type): \(reading.text)")
                            XCTAssertGreaterThanOrEqual(choice.text.count, length, "\(name) \(type): \(reading.text)")
                            length = choice.text.count
                        }
                        size0 = choice.size
                    }
                }
            }
        }
    }

    /// The real view draws the choice the tests above work out.
    func testTheWidgetDrawsTheChoiceMeasuredHere() throws {
        for kind in WidgetReading.Kind.allCases {
            let all = try readings(kind).sorted { $0.text.count < $1.text.count }
            for reading in [all[0], all[all.count / 2], all[all.count - 1]] {
                for (name, family, size) in sizes(kind) {
                    for type in [DynamicTypeSize.large, .accessibility5] {
                        let choice = try XCTUnwrap(shown(reading, family, size, type))
                        let expected = ReadingWidgetContent(choice: choice, label: kind.label, author: reading.author)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        XCTAssertEqual(try image(ReadingWidgetView(reading: reading, family: family), size, type, .light),
                                       try image(expected, size, type, .light), "\(kind) \(name) \(type): \(reading.text)")
                    }
                }
            }
        }
    }

    // MARK: Renders

    private func image(_ view: some View, _ size: CGSize, _ type: DynamicTypeSize, _ style: UIUserInterfaceStyle) throws -> Data {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: view.padding(Self.margin).background(GDColor.todayCard).dynamicTypeSize(type))
        host.safeAreaRegions = []  // a widget has none
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.layoutIfNeeded()
        return try XCTUnwrap(UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.pngData())
    }

    /// Prep's renders (UX spec §8): the shortest, middle and longest item of
    /// each, light and dark, default and largest text, smallest and largest
    /// phones. Written to WIDGET_SHOTS_DIR (default /tmp/gd-widget-shots).
    func testRenders() throws {
        let path = ProcessInfo.processInfo.environment["WIDGET_SHOTS_DIR"] ?? "/tmp/gd-widget-shots"
        let out = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for kind in WidgetReading.Kind.allCases {
            let all = try readings(kind).sorted { $0.text.count < $1.text.count }
            for (length, reading) in [("shortest", all[0]), ("middle", all[all.count / 2]), ("longest", all[all.count - 1])] {
                for (name, family, size) in sizes(kind) where name != "medium-390" {
                    for (label, type) in [("default", DynamicTypeSize.large), ("AX5", .accessibility5)] {
                        for style in [UIUserInterfaceStyle.light, .dark] {
                            let file = "\(kind)_\(name)_\(length)_\(label)_\(style == .dark ? "dark" : "light").png"
                            try image(ReadingWidgetView(reading: reading, family: family), size, type, style)
                                .write(to: out.appendingPathComponent(file))
                        }
                    }
                }
            }
        }
    }
}
