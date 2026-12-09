import XCTest

/// Share publicly (spec r2, P300) in the running app, with relays that answer
/// every query with nothing and reject every event: nothing leaves the app.
final class ShareUITests: XCTestCase {
    private static let text = "Share test morning light"
    /// What this test created and hasn't cleaned up yet. tearDown undoes
    /// only these, so a failure part-way can't leave its account, sheet or
    /// text over Today for the tests after it (P341), and nothing that
    /// isn't the test's own is ever deleted or signed out (P320).
    private var connectedByTest = false
    private var wroteText = false

    override func setUp() {
        continueAfterFailure = false
    }

    /// P341: cleanup first. A fresh launch drops any open sheet; then the
    /// spec A disclosure is dismissed, an unsent share is discarded, the
    /// test's own text is cleared, and the test's own account signed out.
    override func tearDownWithError() throws {
        guard connectedByTest || wroteText else { return }
        let app = AppShellUITests.app(relays: "-uiTestEmptyRelays")
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        if app.buttons["disclosure.notNow"].waitForExistence(timeout: 3) { app.buttons["disclosure.notNow"].tap() }
        app.openTab("Today")
        let dontSend = app.buttons["today.pendingShare.dontSend"]
        if dontSend.waitForExistence(timeout: 2) { dontSend.tap() }
        if wroteText, app.textViews["today.editor"].value as? String == Self.text { clear(app) }
        wroteText = false
        if connectedByTest { signOutIfConnected(app) }
        connectedByTest = false
    }

    /// AC2, AC3, AC5, AC7, AC12 (one pass): no button for a guest; with an
    /// account, the sheet previews the note and Cancel sends nothing; every
    /// relay rejecting reads "Nothing was posted"; the text is untouched;
    /// the pending line offers Don't send.
    func testShareFlowWithRejectingRelays() {
        AppShellUITests.waitOutMidnight()
        let app = AppShellUITests.app(relays: "-uiTestEmptyRelays")
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        signOutIfConnected(app)
        clear(app)

        let text = Self.text
        editor.tap()
        wroteText = true
        editor.typeText(text)
        AppShellUITests.dismissKeyboard(app)
        XCTAssertTrue(app.descendants(matching: .any)["today.privateStatus"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["today.share"].exists, "no Share for a guest")

        // Connect a new account; the spec A sheet gets Not now.
        openAccount(app)
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5))
        app.buttons["account.create"].tap()
        connectedByTest = true
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.no"].waitForExistence(timeout: 5))
        app.buttons["backup.no"].tap()
        app.buttons["Continue without backup"].tap()
        if app.buttons["disclosure.notNow"].waitForExistence(timeout: 10) { app.buttons["disclosure.notNow"].tap() }
        app.openTab("Today")

        let share = app.buttons["today.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "Share for an account with text")
        // Cancel sends nothing and leaves no record.
        share.tap()
        XCTAssertTrue(app.staticTexts["share.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["share.title"].label, "Share publicly?")
        let preview = app.descendants(matching: .any)["share.preview"]
        XCTAssertTrue(preview.exists)
        XCTAssertTrue((preview.value as? String ?? "").contains("🙏 \(text)"), "the preview shows the day's text")
        XCTAssertTrue((preview.value as? String ?? "").hasSuffix("https://gratefulday.space"))
        XCTAssertEqual(app.staticTexts["share.secondLine"].label,
                       "Your journal entry stays encrypted. The text above will be public.")
        XCTAssertTrue(app.descendants(matching: .any)["share.postingAs"].exists)
        app.buttons["share.cancel"].tap()
        XCTAssertFalse(app.staticTexts["share.title"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["today.pendingShare"].exists, "Cancel keeps nothing")

        // Every relay rejects: nothing was posted, and the text is unchanged.
        share.tap()
        XCTAssertTrue(app.buttons["share.confirm"].waitForExistence(timeout: 5))
        app.buttons["share.confirm"].tap()
        let failure = app.staticTexts["share.failure"]
        XCTAssertTrue(failure.waitForExistence(timeout: 40))
        XCTAssertEqual(failure.label, "Couldn't share. Nothing was posted. Your reflection is still saved privately.")
        XCTAssertTrue(app.buttons["share.retry"].exists)
        app.buttons["share.cancel"].tap()
        XCTAssertEqual(app.textViews["today.editor"].value as? String, text, "the reflection is unchanged")
        let pending = app.staticTexts["today.pendingShare"]
        XCTAssertTrue(pending.waitForExistence(timeout: 5))
        XCTAssertTrue(pending.label.hasSuffix("wasn't posted."), pending.label)
        app.buttons["today.pendingShare.dontSend"].tap()
        XCTAssertFalse(pending.waitForExistence(timeout: 2), "Don't send deletes it")

        clear(app)
        wroteText = false
        signOutIfConnected(app)
        connectedByTest = false
    }

    /// The Settings tab keeps its pushed Account screen across tab switches.
    private func openAccount(_ app: XCUIApplication) {
        app.openTab("Settings")
        let row = app.buttons["settings.account"]
        if row.waitForExistence(timeout: 2) { row.tap() }
    }

    private func signOutIfConnected(_ app: XCUIApplication) {
        openAccount(app)
        if app.buttons["account.signOut"].waitForExistence(timeout: 3) {
            app.buttons["account.signOut"].tap()
            app.buttons["signOut.confirm"].tap()
            XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5))
        }
        app.openTab("Today")
    }

    private func clear(_ app: XCUIApplication) {
        let delete = app.buttons["today.delete"]
        guard delete.waitForExistence(timeout: 2) else { return }
        delete.tap()
        app.buttons["Delete"].tap()
        _ = app.staticTexts["today.placeholder"].waitForExistence(timeout: 5)
    }
}
