import XCTest

/// Settings → Account → Acknowledgements (Seth, 4073caa9).
final class AcknowledgementsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The row opens the notices. A fresh store with no account: the screen
    /// offers no Remove, and no real journal or key is read (P320).
    @MainActor
    func testRowOpensTheNotices() throws {
        try openNotices()
    }

    @MainActor
    func testNoticesAtLargestTextSize() throws {
        try openNotices(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    @MainActor
    private func openNotices(_ arguments: [String] = []) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Runs only on a simulator (fresh store).")
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestFreshStore", "-uiTestNoRelays"] + arguments
        app.launch()
        app.openTab("Settings")
        app.buttons["settings.account"].tap()

        let row = app.buttons["account.acknowledgements"]
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 10), "Account is open")
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "the row is in Account")
        XCTAssertEqual(row.label, "Acknowledgements")
        XCTAssertFalse(app.buttons["account.remove"].exists, "no account, so nothing to remove")
        attach(app, "Account")
        row.tap()

        XCTAssertTrue(app.navigationBars["Acknowledgements"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Third-Party Notices"].isHittable, "the notices are on screen")
        attach(app, "Acknowledgements")
        // Text passing under Apple's floating tab bar is skipped, as in
        // AppShellUITests. Dynamic Type is the largest-size test's job.
        try app.performAccessibilityAudit(for: .contrast) { issue in
            issue.element?.frame.intersects(app.tabBars.firstMatch.frame) ?? false
        }

        let license = app.staticTexts["Copyright (c) 2025 Barry Deen"]
        // Fully between the navigation bar and the tab bar. A swipe can carry
        // the line past the top (CI run 49053278224), so once it exists, held
        // drags move it in whichever direction it needs.
        let top = app.navigationBars["Acknowledgements"].frame.maxY, bottom = app.tabBars.firstMatch.frame.minY
        func isClear() -> Bool { license.exists && license.frame.minY >= top && license.frame.maxY <= bottom }
        for _ in 0..<60 where !isClear() {
            guard license.exists else { app.swipeUp(); continue }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: license.frame.minY < top ? 200 : -200)),
                        withVelocity: .default, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(isClear(), "the license text is between the bars: \(license.frame), \(top) to \(bottom)")
        XCTAssertTrue(license.isHittable, "the license text can be scrolled to")
        attach(app, "License text")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
