import SwiftUI
import GratefulDayCore

/// Daily Readers copy (spec P275 §b item 1).
enum ReadersCopy {
    static let label = "Daily Readers"
}

/// The bundled Daily Readers (shared with web, `ReaderLibrary`), at web's
/// default weights (every tradition 80). Reading Preferences come later.
enum DailyReaders {
    static let library: ReaderLibrary? = try? ReaderLibrary.bundled()

    /// The same Reader web shows for this local date at the default weights.
    static func reader(for day: JournalDay) -> ReaderLibrary.Item? {
        guard let library else { return nil }
        return library.reader(forDate: day.dateString, weights: library.defaultWeights)
    }
}

/// Today's Reader: the tradition, the passage as written, then the
/// attribution line in web's format. No commentary, refresh or Share.
struct ReaderPage: View {
    let item: ReaderLibrary.Item
    @Environment(\.wisdomCardLayout) private var reportLayout

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            Text(item.tradition)
                .font(.caption.weight(.medium))
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("readers.tradition")
            Text(item.passage ?? "")
                .font(GDFont.wisdomPassage)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { reportLayout?(.readersPassage, $0) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("readers.passage")
            Text("— \(item.attribution ?? "")")
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { reportLayout?(.readersAttribution, $0) }
                .accessibilityIdentifier("readers.attribution")
        }
    }
}
