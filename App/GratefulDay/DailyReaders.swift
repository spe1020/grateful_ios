import SwiftUI
import GratefulDayCore

/// Daily Readers copy (spec P275 §b items 1 and 4).
enum ReadersCopy {
    static let label = "Daily Readers"
    static let preferencesHeading = "Reading Preferences"
    static let preferencesHelp = "Adjust how often each tradition appears in your Daily Readers."
    static let preferencesZeroNote = "A tradition set to 0 won't appear. If all are 0, every tradition appears."
    static let reset = "Reset"
    static let off = "Off"
}

/// The bundled Daily Readers (shared with web, `ReaderLibrary`) and the
/// person's tradition weights.
///
/// The weights stay on this device: they're never published or sent to a
/// relay, because a tradition weighting can reveal someone's religion (spec
/// item 7). They're removed with the account's local data.
enum DailyReaders {
    static let library: ReaderLibrary? = try? ReaderLibrary.bundled()

    /// UserDefaults key: the weights as a JSON object, "" when never set.
    static let weightsKey = "readers.weights"

    /// The same Reader web shows for this local date with these weights.
    static func reader(for day: JournalDay, weights: [String: Int]) -> ReaderLibrary.Item? {
        library?.reader(forDate: day.dateString, weights: weights)
    }

    /// Stored weights, defaulting each tradition to 80 and clamping to the
    /// slider's range and step, so a damaged value can't skew the pick.
    static func weights(stored: String) -> [String: Int] {
        guard let library else { return [:] }
        let saved = (try? JSONDecoder().decode([String: Int].self, from: Data(stored.utf8))) ?? [:]
        return Dictionary(uniqueKeysWithValues: library.traditions.map { t in
            (t, clamp(saved[t] ?? ReaderLibrary.defaultWeight))
        })
    }

    static func stored(_ weights: [String: Int]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(weights.mapValues(clamp))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func clamp(_ value: Int) -> Int {
        let step = ReaderLibrary.weightStep
        let stepped = Int((Double(value) / Double(step)).rounded()) * step
        return min(max(stepped, ReaderLibrary.weightRange.lowerBound), ReaderLibrary.weightRange.upperBound)
    }

    /// VoiceOver value: the number, with 0 read as "Off" (spec item 8).
    static func spokenValue(_ weight: Int) -> String {
        weight == 0 ? ReadersCopy.off : String(weight)
    }

    /// Removes the weights ("Remove account and local data").
    static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: weightsKey)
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

/// One tradition's slider value between the saved weight and the finger
/// (P310). A drag is held here and saved once, on release: saving every step
/// re-rendered Settings and Today, and on a slow CI runner the slider ended
/// on an earlier value after the finger had lifted (run 47561490258: 5, then
/// back to 40), most likely a late render pushing it back in. A change with no drag in progress, such
/// as a VoiceOver increment, is saved at once. With no drag, the slider shows
/// the saved weight, so a change from elsewhere (Reset, relaunch) shows.
struct WeightDraft: Equatable {
    private(set) var isEditing = false
    private(set) var dragged: Int?

    /// The value to show: the drag while one is in progress, else the saved weight.
    func shown(saved: Int) -> Int {
        isEditing ? (dragged ?? saved) : saved
    }

    /// A new slider value. Returns the weight to save now, or nil during a drag.
    mutating func set(_ value: Double) -> Int? {
        let weight = DailyReaders.clamp(Int(value.rounded()))
        guard isEditing else { return weight }
        dragged = weight
        return nil
    }

    /// The slider's editing state changed. On release, returns the dragged
    /// weight to save (nil if the finger never moved it).
    mutating func editingChanged(_ editing: Bool) -> Int? {
        if editing {
            isEditing = true
            return nil
        }
        let weight = dragged
        isEditing = false
        dragged = nil
        return weight
    }
}

/// Settings → Reading Preferences: one slider per tradition, in web's order,
/// 0–100 in steps of 5, and Reset. Changes apply to Today at once (on release
/// for a drag).
struct ReadingPreferencesSection: View {
    @AppStorage(DailyReaders.weightsKey) private var stored = ""

    var body: some View {
        if let library = DailyReaders.library {
            let weights = DailyReaders.weights(stored: stored)
            Section {
                ForEach(library.traditions, id: \.self) { tradition in
                    WeightSlider(tradition: tradition,
                                 saved: weights[tradition] ?? ReaderLibrary.defaultWeight) { weight in
                        // Read the latest storage, not this render's copy.
                        var next = DailyReaders.weights(stored: stored)
                        next[tradition] = weight
                        stored = DailyReaders.stored(next)
                    }
                }
                Button(ReadersCopy.reset) {
                    stored = DailyReaders.stored(library.defaultWeights)
                }
                .accessibilityIdentifier("readers.reset")
            } header: {
                Text(ReadersCopy.preferencesHeading)
            } footer: {
                Text("\(ReadersCopy.preferencesHelp)\n\(ReadersCopy.preferencesZeroNote)")
            }
        }
    }
}

private struct WeightSlider: View {
    let tradition: String
    let saved: Int
    let save: (Int) -> Void
    @State private var draft = WeightDraft()

    var body: some View {
        let value = draft.shown(saved: saved)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tradition)
                Spacer()
                Text(DailyReaders.spokenValue(value))
                    .monospacedDigit()
                    .foregroundStyle(GDColor.mutedForeground)
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { Double(value) },
                                  set: { print("P313-TEMP \(tradition) set \($0) editing=\(draft.isEditing)"); if let weight = draft.set($0) { save(weight) } }),
                   in: Double(ReaderLibrary.weightRange.lowerBound)...Double(ReaderLibrary.weightRange.upperBound),
                   step: Double(ReaderLibrary.weightStep),
                   onEditingChanged: { print("P313-TEMP \(tradition) editingChanged \($0)"); if let weight = draft.editingChanged($0) { save(weight) } })
                .accessibilityLabel(tradition)
                .accessibilityValue(DailyReaders.spokenValue(value))
                .accessibilityIdentifier("readers.weight.\(tradition)")
        }
    }
}
