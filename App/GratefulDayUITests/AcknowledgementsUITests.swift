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
        for _ in 0..<40 where !(license.exists && license.frame.midY < app.frame.midY) {
            app.swipeUp()
        }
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
