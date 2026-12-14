import SwiftUI
import XCTest
@testable import GratefulDay

/// Widget links (1.1 engineering plan §4; Audit L1–L5, E2).
@MainActor
final class TodayLinkTests: XCTestCase {
    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text), text) }

    func testEachLinkIsItsOwnPlaceAndCarriesNothingElse() {
        XCTAssertEqual(TodayLink.allCases.map(\.url.absoluteString), [
            "gratefulday-widget://today/gratitude",
            "gratefulday-widget://today/affirmation",
            "gratefulday-widget://today/wisdom",
        ])
        for link in TodayLink.allCases { XCTAssertEqual(TodayLink(link.url), link) }
    }

    func testAnythingButAnExactLinkNamesNoPlace() throws {
        for text in [
            "gratefulday-widget://today/", "gratefulday-widget://today", "gratefulday-widget:", "gratefulday-widget://today/readers",
            "gratefulday-widget://today/Wisdom", "GRATEFULDAY-WIDGET://today/wisdom", "gratefulday-widget://Today/wisdom",
            "gratefulday-widget://today/wisdom/", "gratefulday-widget://today//wisdom", "gratefulday-widget://today/wisdom/extra",
            "gratefulday-widget://today/wisdom?date=2026-12-13", "gratefulday-widget://today/gratitude?text=hello",
            "gratefulday-widget://today/wisdom#x", "gratefulday-widget://user@today/wisdom", "gratefulday-widget://today:80/wisdom",
            "gratefulday-widget://today/%77isdom", "gratefulday-widget://today/../wisdom", "gratefulday://today/wisdom",
            "https://gratefulday.space/today/wisdom", "wisdom", "file:///today/wisdom",
        ] {
            XCTAssertNil(TodayLink(try url(text)), text)
        }
    }

    /// L2: no other app or website has a link that opens this one.
    func testTheAppRegistersNoLinkAddress() {
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes"))
        XCTAssertEqual(Bundle.main.bundleIdentifier, "app.gratefulday.ios", "reads the app's own Info.plist")
    }

    func testALinkIsHandedOverOnce() {
        let model = TodayLinkModel()
        XCTAssertTrue(model.receive(TodayLink.gratitude.url, isAnythingOpen: false))
        XCTAssertEqual(model.take(isAnythingOpen: false), .gratitude)
        XCTAssertNil(model.take(isAnythingOpen: false))
    }

    func testALinkArrivingOverASheetIsDroppedAndNotReplayed() {
        let model = TodayLinkModel()
        XCTAssertFalse(model.receive(TodayLink.wisdom.url, isAnythingOpen: true), "stays where it is")
        XCTAssertNil(model.pending)
        XCTAssertNil(model.take(isAnythingOpen: false), "nothing left once the sheet closes")
    }

    /// E2: the publish disclosure appears while a cold start waits.
    func testASheetOpeningWhileALinkWaitsDropsIt() {
        let model = TodayLinkModel()
        XCTAssertTrue(model.receive(TodayLink.gratitude.url, isAnythingOpen: false))
        XCTAssertNil(model.take(isAnythingOpen: true))
        XCTAssertNil(model.take(isAnythingOpen: false), "not replayed")
    }

    func testANewerTapReplacesAWaitingOne() throws {
        let model = TodayLinkModel()
        _ = model.receive(TodayLink.gratitude.url, isAnythingOpen: false)
        _ = model.receive(TodayLink.wisdom.url, isAnythingOpen: false)
        XCTAssertEqual(model.pending, .wisdom)
        XCTAssertTrue(model.receive(try url("gratefulday-widget://today/other"), isAnythingOpen: false), "an unknown link still opens Today")
        XCTAssertNil(model.pending)
        _ = model.receive(TodayLink.gratitude.url, isAnythingOpen: false)
        _ = model.receive(TodayLink.wisdom.url, isAnythingOpen: true)
        XCTAssertNil(model.pending, "a dropped tap doesn't bring back an older one")
        _ = model.receive(TodayLink.gratitude.url, isAnythingOpen: false)
        model.drop()
        XCTAssertNil(model.take(isAnythingOpen: false))
    }

    func testWhenTodayCanAct() {
        let states: [TodayEditorModel.LoadState?] = [nil, .loading, .ready, .readFailed, .blocked]
        func acts(_ link: TodayLink?, onScreen: Bool = true) -> [Bool] {
            states.map { TodayLinkGate(link: link, isOnScreen: onScreen, loadState: $0).canAct }
        }
        // Locked or unreadable: the editor link waits for an unlock.
        XCTAssertEqual(acts(.gratitude), [false, false, true, false, true])
        XCTAssertEqual(acts(.affirmation), [true, true, true, true, true])
        XCTAssertEqual(acts(.wisdom), [true, true, true, true, true])
        XCTAssertEqual(acts(nil), Array(repeating: false, count: 5))
        for link in TodayLink.allCases { XCTAssertEqual(acts(link, onScreen: false), Array(repeating: false, count: 5)) }
    }

    /// The check sees a real presentation, from the root or from deep inside.
    func testOpenScreensAreFound() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UINavigationController(rootViewController: UIViewController())
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        XCTAssertFalse(PresentedScreens.isPresenting(root))
        let screens = [UIViewController(), UIAlertController(title: "t", message: nil, preferredStyle: .alert),
                       UIAlertController(title: "t", message: nil, preferredStyle: .actionSheet)]
        for screen in screens {
            root.topViewController?.present(screen, animated: false)
            XCTAssertTrue(PresentedScreens.isPresenting(root))
            XCTAssertTrue(PresentedScreens.isAnyOpen)
            let closed = expectation(description: "closed")
            screen.dismiss(animated: false) { closed.fulfill() }
            wait(for: [closed], timeout: 5)
            XCTAssertFalse(PresentedScreens.isPresenting(root))
        }
    }
}
