import SwiftUI
import DailyContent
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

    /// Removes the weights ("Delete account").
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
                .font(GDFont.chip)
                .foregroundStyle(GDColor.accentText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, GDSpacing.chipVertical)
                .padding(.horizontal, GDSpacing.chipHorizontal)
                .overlay(Capsule().strokeBorder(GDColor.accentText, lineWidth: GDSize.hairline))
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
                .foregroundStyle(GDColor.metadataText)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { reportLayout?(.readersAttribution, $0) }
                .accessibilityIdentifier("readers.attribution")
        }
    }
}

/// One tradition's slider value between the saved weight and the finger
/// (P310, P315). A drag is held here and saved once, when the touch ends:
/// saving every step re-rendered Settings and Today, and on a slow CI runner
/// the slider ended on an earlier value after the finger had lifted (run
/// 47561490258: 5, then back to 40), most likely a late render pushing it
/// back in. Any change made with no touch tracking, such as a VoiceOver
/// increment, is saved at once. Whether a touch is tracking comes from
/// UIKit (`UISlider.isTracking`), not from SwiftUI's editing callbacks: on
/// iOS 26.5 SwiftUI sent editing-began for a change with no touch and never
/// sent editing-ended (run 47576067112), so nothing was saved.
struct WeightDraft: Equatable {
    private(set) var dragged: Int?

    /// The value to show: the drag while one is held, else the saved weight.
    func shown(saved: Int) -> Int {
        dragged ?? saved
    }

    /// A new slider value. Returns the weight to save now, or nil while a
    /// touch is tracking.
    mutating func changed(_ value: Double, tracking: Bool) -> Int? {
        let weight = DailyReaders.clamp(Int(value.rounded()))
        guard tracking else {
            dragged = nil
            return weight
        }
        dragged = weight
        return nil
    }

    /// The touch ended or was cancelled. Returns the dragged weight to save
    /// (nil if the touch never moved the slider).
    mutating func touchEnded() -> Int? {
        defer { dragged = nil }
        return dragged
    }
}

/// Settings → Reading Preferences: one slider per tradition, in web's order,
/// 0–100 in steps of 5, and Reset. Changes apply to Today at once (when the
/// touch ends, for a drag).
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
            WeightSliderControl(
                tradition: tradition, saved: saved, shown: value,
                changed: { weight, tracking in
                    if let weight = draft.changed(Double(weight), tracking: tracking) { save(weight) }
                },
                touchEnded: {
                    if let weight = draft.touchEnded() { save(weight) }
                })
        }
    }
}

/// A UISlider over 0–1 (weight / 100), so it can tell a touch drag (UIKit
/// tracking) from any other change.
private struct WeightSliderControl: UIViewRepresentable {
    let tradition: String
    let saved: Int
    let shown: Int
    let changed: (Int, Bool) -> Void
    let touchEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SteppedSlider {
        let slider = SteppedSlider()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.minimumTrackTintColor = UIColor(GDColor.accent)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.valueChanged(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.touchEnded(_:)),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: SteppedSlider, context: Context) {
        context.coordinator.parent = self
        // While a touch is tracking the finger owns the value, so a render
        // can't push an older one in; otherwise show the saved weight, so
        // Reset and other outside changes appear.
        if !slider.isTracking {
            slider.value = Float(saved) / 100
        }
        slider.accessibilityLabel = tradition
        slider.accessibilityValue = DailyReaders.spokenValue(shown)
        slider.accessibilityIdentifier = "readers.weight.\(tradition)"
    }

    final class Coordinator: NSObject {
        var parent: WeightSliderControl?

        @objc func valueChanged(_ slider: SteppedSlider) {
            let weight = DailyReaders.clamp(Int((Double(slider.value) * 100).rounded()))
            if slider.isTracking {
                // Snap the thumb to the 5-point step as it moves.
                slider.value = Float(weight) / 100
            }
            slider.accessibilityValue = DailyReaders.spokenValue(weight)
            parent?.changed(weight, slider.isTracking)
        }

        @objc func touchEnded(_ slider: SteppedSlider) {
            parent?.touchEnded()
        }
    }
}

/// VoiceOver's increment and decrement move one 5-point step (UIKit's
/// default is a tenth of the range) and send `.valueChanged` with no touch.
final class SteppedSlider: UISlider {
    override func accessibilityIncrement() { step(+1) }
    override func accessibilityDecrement() { step(-1) }

    private func step(_ direction: Int) {
        let weight = DailyReaders.clamp(Int((Double(value) * 100).rounded()) + direction * ReaderLibrary.weightStep)
        setValue(Float(weight) / 100, animated: false)
        sendActions(for: .valueChanged)
    }
}
