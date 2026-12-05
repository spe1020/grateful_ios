import XCTest
import SwiftUI
import GratefulDayCore
@testable import GratefulDay

/// Daily Readers app side (P275 §b): weights storage, the Today page, removal.
@MainActor
final class DailyReadersTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        suite = "readers-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    func testCopy() {
        XCTAssertEqual(ReadersCopy.label, "Daily Readers")
        XCTAssertEqual(ReadersCopy.preferencesHeading, "Reading Preferences")
        XCTAssertEqual(ReadersCopy.preferencesHelp, "Adjust how often each tradition appears in your Daily Readers.")
        XCTAssertEqual(ReadersCopy.preferencesZeroNote, "A tradition set to 0 won't appear. If all are 0, every tradition appears.")
    }

    /// Unset or damaged storage reads as every tradition at 80, in web's order.
    func testDefaultsAndDamagedStorage() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        for stored in ["", "not json", "[1,2]", #"{"Stoic":"x"}"#] {
            XCTAssertEqual(DailyReaders.weights(stored: stored), lib.defaultWeights, stored)
        }
        XCTAssertEqual(DailyReaders.weights(stored: #"{"Stoic":250,"Jewish":-4,"Taoist":42,"Other":5}"#),
                       lib.defaultWeights.merging(["Stoic": 100, "Jewish": 0, "Taoist": 40]) { $1 })
    }

    /// B3/B5: a change round-trips through storage (and so a restart), and
    /// Reset's value is every tradition at 80.
    func testWeightsRoundTripAndReset() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        var w = lib.defaultWeights; w["Buddhist"] = 0; w["Islamic"] = 35
        let stored = DailyReaders.stored(w)
        defaults.set(stored, forKey: DailyReaders.weightsKey)
        XCTAssertEqual(DailyReaders.weights(stored: defaults.string(forKey: DailyReaders.weightsKey) ?? ""), w)
        XCTAssertEqual(DailyReaders.weights(stored: DailyReaders.stored(lib.defaultWeights)).values.sorted(), Array(repeating: 80, count: 6))
    }

    /// Spec item 8: 0 is read as "Off", other values as the number.
    func testSpokenValue() {
        XCTAssertEqual(DailyReaders.spokenValue(0), "Off")
        XCTAssertEqual(DailyReaders.spokenValue(80), "80")
    }

    /// Spec item 6: a weight change can change today's Reader.
    func testWeightsChangeTodaysReader() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        let day = JournalDay(containing: ISO8601DateFormatter().date(from: "2026-12-05T18:00:00Z")!, timeZone: TimeZone(identifier: "America/Chicago")!)
        let shown = try XCTUnwrap(DailyReaders.reader(for: day, weights: lib.defaultWeights))
        var w = lib.defaultWeights; w[shown.tradition] = 0
        XCTAssertNotEqual(DailyReaders.reader(for: day, weights: w)?.tradition, shown.tradition)
    }

    /// Spec item 7: "Remove account and local data" removes the weights.
    func testRemovingLocalDataRemovesTheWeights() {
        defaults.set(#"{"Stoic":0}"#, forKey: DailyReaders.weightsKey)
        let store = JournalStore(location: StoreLocation(directory: root.appendingPathComponent("Store")), defaults: defaults)
        store.openIfPossible(protectedDataAvailable: true)
        XCTAssertTrue(store.removeAllData())
        XCTAssertNil(defaults.object(forKey: DailyReaders.weightsKey))
    }

    /// B3: the weights never reach anything published. The only events the
    /// app builds carry journal text or the 30078 settings, and neither
    /// reads the weights key.
    func testWeightsAreNotInTheSettingsEvent() {
        defaults.set(#"{"Stoic":0,"Christian":100}"#, forKey: DailyReaders.weightsKey)
        let json = AppSettings(privacyDefault: true, celebratedMilestones: [7]).serialized()
        for t in ["Stoic", "Christian", "readers", "weights"] { XCTAssertFalse(json.contains(t), t) }
    }

    /// P310: a drag is held and saved once, on release; a change with no drag
    /// (VoiceOver) is saved at once; with no drag the saved weight shows.
    func testWeightDraftSavesOnReleaseAndVoiceOverAtOnce() {
        var draft = WeightDraft()
        XCTAssertEqual(draft.shown(saved: 80), 80)
        // VoiceOver: no editing callbacks, each step saves.
        XCTAssertEqual(draft.set(75), 75)
        XCTAssertEqual(draft.shown(saved: 75), 75)
        // Drag: nothing saved until release, and a stale saved value isn't shown.
        XCTAssertNil(draft.editingChanged(true))
        XCTAssertNil(draft.set(40))
        XCTAssertNil(draft.set(4.6))
        XCTAssertEqual(draft.shown(saved: 40), 5, "the drag, not a late render's value")
        XCTAssertNil(draft.set(0))
        XCTAssertEqual(draft.shown(saved: 80), 0)
        XCTAssertEqual(draft.editingChanged(false), 0)
        // After release, outside changes (Reset, relaunch) show.
        XCTAssertEqual(draft.shown(saved: 80), 80)
        // A touch that never moves the thumb saves nothing.
        XCTAssertNil(draft.editingChanged(true))
        XCTAssertNil(draft.editingChanged(false))
        XCTAssertEqual(draft, WeightDraft())
    }

    /// P310: in the real Settings section, a VoiceOver decrement on a
    /// slider is saved at once, and a change made elsewhere shows on it.
    /// SwiftUI's Slider is a UISlider here. VoiceOver's decrement sets the
    /// value and sends `.valueChanged` with no touch; this does the same.
    /// (`accessibilityDecrement()` itself is a no-op in a unit test, where
    /// UIKit's accessibility support isn't loaded.) SwiftUI wraps such a
    /// change in editing began and ended (checked with a print on this
    /// iOS), so it's saved at once either way; the WeightDraft test above
    /// covers a change that comes with no editing events.
    func testVoiceOverAdjustmentIsSaved() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        XCTAssertEqual(lib.traditions.prefix(2), ["Christian", "Stoic"])
        defaults.set(DailyReaders.stored(lib.defaultWeights), forKey: DailyReaders.weightsKey)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 2000))
        window.rootViewController = UIHostingController(rootView: List { ReadingPreferencesSection() }.defaultAppStorage(defaults))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func settle() {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.layoutIfNeeded()
        }
        func sliders() -> [UISlider] {
            func all(_ v: UIView) -> [UISlider] { (v as? UISlider).map { [$0] } ?? v.subviews.flatMap(all) }
            return all(window).sorted { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
        }
        settle()
        XCTAssertEqual(sliders().count, lib.traditions.count)
        // SwiftUI maps the 0–100 range to the UISlider's 0–1.
        func weight(_ slider: UISlider) -> Int { Int((slider.value * 100).rounded()) }
        let stoic = sliders()[1]
        XCTAssertEqual(weight(stoic), 80)
        XCTAssertFalse(stoic.isTracking)
        stoic.setValue(0.7, animated: false)
        print("P313-TEMP sendActions start")
        stoic.sendActions(for: .valueChanged)
        print("P313-TEMP sendActions returned")
        settle()
        // P313-TEMP: when (if ever) the save lands after the change.
        let start = Date()
        for wait in [0.0, 0.3, 0.6, 1.0, 2.0] {
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            print("P313-TEMP +\(Int(Date().timeIntervalSince(start) * 1000))ms stored=\(defaults.string(forKey: DailyReaders.weightsKey) ?? "nil") slider=\(sliders()[1].value) tracking=\(sliders()[1].isTracking)")
        }
        let saved = DailyReaders.weights(stored: defaults.string(forKey: DailyReaders.weightsKey) ?? "")
        XCTAssertEqual(saved["Stoic"], 70, "saved without a drag")
        XCTAssertEqual(saved.filter { $0.key != "Stoic" }.values.sorted(), Array(repeating: 80, count: 5))
        XCTAssertEqual(weight(sliders()[1]), saved["Stoic"])
        // A change from elsewhere (Reset, another screen) shows on the slider.
        defaults.set(#"{"Stoic":0}"#, forKey: DailyReaders.weightsKey)
        settle()
        print("P313-TEMP after outside change slider=\(sliders()[1].value)")
        XCTAssertEqual(weight(sliders()[1]), 0)
        XCTAssertEqual(weight(sliders()[0]), 80)
    }
}

/// Spec item 8: every verified passage and its attribution get their full
/// height on the Today card at the largest text sizes, not just today's.
@MainActor
final class ReaderPageLayoutTests: XCTestCase {
    private final class Box: @unchecked Sendable { var sizes: [WisdomCardLayoutPart: CGSize] = [:] }

    func testEveryPassageGetsItsFullHeight() throws {
        let lib = try XCTUnwrap(DailyReaders.library)
        let items = lib.items.filter(\.isVerified)
        XCTAssertGreaterThan(items.count, 180)
        let wisdom = try XCTUnwrap(DailyWisdom.library?.item(forDate: "2026-12-05"))
        for (size, width) in [(DynamicTypeSize.accessibility5, CGFloat(375)), (.accessibility5, 440), (.large, 375)] {
            var squeezed: [String] = []
            for item in items {
                let box = Box()
                let pages = TodayCardPage.pages(
                    wisdom: AnyView(WisdomCard(item: wisdom, isPinned: false) {}),
                    affirmation: AnyView(AffirmationPage(text: "Short.")),
                    readers: AnyView(ReaderPage(item: item)))
                let root = ScrollView {
                    TodayCard(pages: pages, selection: .constant("readers"))
                        .padding(.horizontal, GDSpacing.medium)
                }
                .dynamicTypeSize(size)
                .environment(\.wisdomCardLayout) { part, laidOut in box.sizes[part] = laidOut }
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 874))
                window.rootViewController = UIHostingController(rootView: root)
                window.makeKeyAndVisible()
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                window.layoutIfNeeded()
                window.isHidden = true
                let expected: [(WisdomCardLayoutPart, Text)] = [
                    (.readersPassage, Text(item.passage ?? "").font(GDFont.wisdomPassage)),
                    (.readersAttribution, Text("— \(item.attribution ?? "")").font(GDFont.sectionLabel)),
                ]
                for (part, text) in expected {
                    guard let laidOut = box.sizes[part] else { squeezed.append("\(item.id) \(part) (no layout)"); continue }
                    let full = UIHostingController(rootView: text.dynamicTypeSize(size))
                        .sizeThatFits(in: CGSize(width: laidOut.width, height: .greatestFiniteMagnitude)).height
                    if laidOut.height < full - 0.5 { squeezed.append("\(item.id) \(part) (\(laidOut.height) of \(full) pt)") }
                }
            }
            XCTAssertTrue(squeezed.isEmpty, "\(size) at \(Int(width)) pt: \(squeezed.count) squeezed, first: \(squeezed.prefix(5))")
        }
    }
}
