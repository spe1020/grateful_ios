import SwiftUI
import DailyContent
import GratefulDayCore

/// Today card copy (Prep, PLANS/GRATEFUL_DAY_IOS_TODAY_CARD_SPEC_2026_11_23.md).
enum TodayCardCopy {
    /// The card's own title. None for now (spec Q1): each page carries its
    /// own label. One string, so Seth's choice is a one-line change.
    static let title: String? = nil
    static let wisdomLabel = "Daily Wisdom"
    static let affirmationLabel = "Daily Affirmation"
    static let readersLabel = ReadersCopy.label
    /// VoiceOver: the page control.
    static let pagesLabel = "Card page"
    static func pageValue(_ label: String, position: Int, count: Int) -> String {
        "\(label), \(position) of \(count)"
    }
    static func showPage(_ label: String) -> String { "Show \(label)" }
}

/// The bundled Daily Affirmations (shared with web, `AffirmationLibrary`).
enum DailyAffirmation {
    static let library: AffirmationLibrary? = try? AffirmationLibrary.bundled()

    /// The same line web shows for this local date.
    static func text(for day: JournalDay) -> String? {
        library?.affirmation(forDate: day.dateString)
    }
}

/// The card's content types, in their fixed order (spec §0–1). Daily
/// Readers is the third page (P275 §b item 1) whenever there's a verified
/// Reader for the day, so it never shows as an empty page.
enum TodayCardKind: String, CaseIterable {
    case wisdom, affirmation, readers
}

/// One page of the Today card. The pager takes a list of these, so a later
/// page (Daily Readers) is one more entry.
struct TodayCardPage: Identifiable {
    let kind: TodayCardKind
    let label: String
    let content: AnyView
    var id: String { kind.rawValue }

    /// Today's pages, in `TodayCardKind` order, for the kinds that have
    /// content today.
    static func pages(wisdom: AnyView?, affirmation: AnyView?, readers: AnyView? = nil) -> [TodayCardPage] {
        var pages: [TodayCardPage] = []
        if let wisdom { pages.append(TodayCardPage(kind: .wisdom, label: TodayCardCopy.wisdomLabel, content: wisdom)) }
        if let affirmation { pages.append(TodayCardPage(kind: .affirmation, label: TodayCardCopy.affirmationLabel, content: affirmation)) }
        if let readers { pages.append(TodayCardPage(kind: .readers, label: TodayCardCopy.readersLabel, content: readers)) }
        return pages
    }
}

/// Which page Today shows. Device-local, never synced: each day opens on the
/// first page; within a day the last page viewed is kept, across relaunches.
enum TodayCardSelection {
    static let defaultsKey = "today.card.page"

    /// `stored` is "YYYY-MM-DD|pageId".
    static func page(stored: String?, today: String, pageIds: [String]) -> String? {
        guard let first = pageIds.first else { return nil }
        guard let stored, let bar = stored.firstIndex(of: "|"),
              stored[..<bar] == today else { return first }
        let id = String(stored[stored.index(after: bar)...])
        return pageIds.contains(id) ? id : first
    }

    static func stored(today: String, pageId: String) -> String { "\(today)|\(pageId)" }

    /// One page on from `index` (swipe, VoiceOver adjust). Never wraps.
    static func step(from index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + delta, 0), count - 1)
    }
}

/// Where each page really is in the pager. A plain object, so scrolling
/// doesn't redraw the card.
@MainActor
final class TodayCardPositions {
    struct Place: Equatable { var minX: CGFloat, width: CGFloat }
    var places: [String: Place] = [:]

    /// The pager sits exactly on a page other than `page`. Anywhere between
    /// two pages is a swipe or an animation, which must not be interrupted.
    func restsOnAnotherPage(than page: String) -> Bool {
        guard let place = places[page], place.width > 0 else { return false }
        let pagesAway = place.minX / place.width
        return abs(pagesAway) > 0.5 && abs(pagesAway - pagesAway.rounded()) * place.width < 1
    }
}

/// One card that shows one page at a time. Swipe (no wrap-around) or tap a
/// dot to change page; VoiceOver uses the adjustable page control or its
/// actions instead of swiping. Every page is laid out at once at its full
/// height; the card takes the current page's height and animates to the next
/// one's on a page change (Seth, 5dabbb8e item 10).
struct TodayCard: View {
    let pages: [TodayCardPage]
    @Binding var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each page's own full height, by page id.
    @State private var heights: [String: CGFloat] = [:]
    /// The height drawn: the current page's. Nil until it has been measured;
    /// the card is then as tall as its tallest page for that first pass.
    @State private var shownHeight: CGFloat?
    @State private var positions = TodayCardPositions()

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            if let title = TodayCardCopy.title {
                Text(title)
                    .font(GDFont.sectionLabel)
                    .foregroundStyle(GDColor.foreground)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(pages) { page in
                        VStack(alignment: .leading, spacing: GDSpacing.small) {
                            Eyebrow(page.label)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("todayCard.label.\(page.id)")
                            page.content
                        }
                        .padding(.horizontal, GDSpacing.medium)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .containerRelativeFrame(.horizontal)
                        .onGeometryChange(for: TodayCardPositions.Place.self, of: {
                            .init(minX: $0.frame(in: .scrollView(axis: .horizontal)).minX, width: $0.size.width)
                        }) { positions.places[page.id] = $0 }
                        // Its own full height, never squeezed or stretched
                        // to the card's; then cut to the card from the top.
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                            heights[page.id] = height
                            // Not a page change (first layout, text size, a
                            // new day's text): no animation.
                            if page.id == current { shownHeight = height }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("todayCard.page.\(page.id)")
                        // Only the page on screen is read and reachable.
                        .accessibilityHidden(page.id != current)
                        .id(page.id)
                    }
                }
                .scrollTargetLayout()
                .frame(height: shownHeight, alignment: .top)
            }
            .frame(height: shownHeight)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selection)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("todayCard.pager")
            // `scrollPosition` doesn't apply its starting value on first
            // layout: without this a relaunch shows Wisdom while the kept
            // page (and VoiceOver) is Affirmation.
            .onAppear { if let current { proxy.scrollTo(current, anchor: .leading) } }
            // A new day resets the page without a scroll (spec 5); keep the
            // pager on the page the selection names.
            .onChange(of: current) { _, page in
                guard let page else { return }
                withAnimation(pageAnimation) {
                    if let height = heights[page] { shownHeight = height }
                    proxy.scrollTo(page, anchor: .leading)
                }
            }
            // SwiftUI can drop that scroll while Today is still appearing (a
            // widget tap changes tab and page at once; seen on iOS 26): the
            // dots then say one page and the card shows another, for good.
            .task(id: current) {
                for _ in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(350))  // past the page animation
                    guard !Task.isCancelled, let current else { return }
                    if positions.restsOnAnotherPage(than: current) { proxy.scrollTo(current, anchor: .leading) }
                }
            }
            }

            if pages.count > 1 {
                pageDots
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, GDSpacing.medium)
        // The dots' 44 pt tap targets already leave room below them.
        .padding(.bottom, pages.count > 1 ? GDSpacing.small : GDSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(fill: GDColor.todayCard, border: GDColor.todayCardBorder)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("todayCard")
    }

    private var current: String? { selection ?? pages.first?.id }
    static let pageChange = Animation.easeInOut(duration: 0.25)
    private var pageAnimation: Animation? { reduceMotion ? nil : Self.pageChange }
    private var currentIndex: Int { pages.firstIndex { $0.id == current } ?? 0 }

    private func go(to index: Int) {
        guard pages.indices.contains(index) else { return }
        withAnimation(pageAnimation) { selection = pages[index].id }
    }

    private var pageDots: some View {
        HStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                Button { go(to: index) } label: {
                    // The current page is a wide accent pill, so the state
                    // isn't colour alone.
                    Capsule()
                        .fill(index == currentIndex ? GDColor.dotActive : GDColor.dotInactive)
                        .frame(width: index == currentIndex ? GDSize.dotActiveWidth : GDSize.dot, height: GDSize.dot)
                        .frame(width: GDSize.minTapTarget, height: GDSize.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        // One adjustable element for VoiceOver: swipe up/down or the actions
        // change page, so a horizontal swipe is never needed.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TodayCardCopy.pagesLabel)
        .accessibilityValue(TodayCardCopy.pageValue(pages[currentIndex].label,
                                                    position: currentIndex + 1, count: pages.count))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: go(to: TodayCardSelection.step(from: currentIndex, by: 1, count: pages.count))
            case .decrement: go(to: TodayCardSelection.step(from: currentIndex, by: -1, count: pages.count))
            @unknown default: break
            }
        }
        .accessibilityActions {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                if index != currentIndex {
                    Button(TodayCardCopy.showPage(page.label)) { go(to: index) }
                }
            }
        }
        .accessibilityIdentifier("todayCard.dots")
    }
}

/// Today's affirmation, shown as written, with no action.
struct AffirmationPage: View {
    let text: String

    var body: some View {
        Text(text)
            .displayFont(.affirmation)
            .foregroundStyle(GDColor.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, GDSpacing.affirmationVertical)
            .accessibilityIdentifier("affirmation.text")
    }
}
