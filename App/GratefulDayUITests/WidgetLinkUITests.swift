import XCTest

/// Widget links in the running app (1.1 UX spec §4, engineering plan §4).
/// `XCUIApplication.open` always restarts the app, so it stands for a cold
/// start only; `tap` reaches the running app (see `UITestLinks`).
final class WidgetLinkUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestNoRelays", "-uiTestLinks"] + extra
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        return app
    }

    /// A widget tap while the app is running.
    private func tap(_ place: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("app.gratefulday.uiTestLink.\(place)" as CFString), nil, nil, true)
    }

    @MainActor
    private func text(_ app: XCUIApplication) -> String { app.textViews["today.editor"].value as? String ?? "" }

    /// The editor has the keyboard and is on screen above it.
    @MainActor
    private func assertReadyToType(_ app: XCUIApplication, line: UInt = #line) {
        let done = app.buttons["today.keyboardDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the keyboard is up", line: line)
        Thread.sleep(forTimeInterval: 1)   // let the scroll settle
        let editor = app.textViews["today.editor"].frame
        XCTAssertLessThan(editor.minY, done.frame.minY, "the editor starts above the keyboard", line: line)
        XCTAssertGreaterThan(editor.maxY, 60, "the editor isn't scrolled off the top", line: line)
    }

    @MainActor
    private func assertPage(_ id: String, _ app: XCUIApplication, line: UInt = #line) {
        let element = app.staticTexts[id]
        XCTAssertTrue(element.waitForExistence(timeout: 10), id, line: line)
        // Where the words are, not only what the dots and VoiceOver say: the
        // card once stayed on the other page (CI run 49147746954).
        Thread.sleep(forTimeInterval: 1.5)
        let card = app.descendants(matching: .any)["todayCard"].frame, f = element.frame
        XCTAssertTrue(f.minX >= card.minX - 1 && f.maxX <= card.maxX + 1, "\(id) is the page shown", line: line)
        XCTAssertGreaterThanOrEqual(f.minY, 0, "\(id) starts on screen", line: line)
        XCTAssertLessThan(f.minY, app.windows.firstMatch.frame.maxY, line: line)
    }

    @MainActor
    func testEachLinkReachesItsPlaceFromAnotherTab() throws {
        let app = launch()
        // Repeated, because the card dropped this page change only sometimes.
        for _ in 0..<3 {
            for tab in ["Settings", "Calendar"] {
                for (place, id) in [("affirmation", "affirmation.text"), ("wisdom", "wisdom.passage")] {
                    app.openTab(tab)
                    tap(place)
                    assertPage(id, app)
                    XCTAssertTrue(app.tabBars.buttons["Today"].isSelected)
                    XCTAssertFalse(app.buttons["today.keyboardDone"].exists, "reading opens no keyboard")
                }
            }
        }
        app.openTab("Calendar")
        tap("gratitude")
        assertReadyToType(app)
        app.typeText("Typed straight away")
        // `typeText` can return before the app has taken every key: in CI run
        // 49199280023 the last letters showed 0.4 s after the read began.
        // Letters that never arrive still fail.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Typed straight away"), object: app.textViews["today.editor"])
        _ = XCTWaiter().wait(for: [typed], timeout: 10)
        XCTAssertEqual(text(app), "Typed straight away")
    }

    /// The card was left on Affirmation and the app is reopened on a new day:
    /// Wisdom itself is on screen, not only marked by the dots.
    @MainActor
    func testReopeningOnANewDayShowsWisdom() throws {
        AppShellUITests.waitOutMidnight()
        let app = launch()
        let date = app.staticTexts["today.date"]
        for _ in 0..<3 {
            tap("affirmation")
            assertPage("affirmation.text", app)
            let before = date.label
            tap("nextDay")
            Thread.sleep(forTimeInterval: 0.5)
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
            app.activate()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: date)
            XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 10), .completed, "Today moved to the next day")
            assertPage("wisdom.passage", app)
            XCTAssertFalse(app.staticTexts["affirmation.text"].exists)
        }
    }

    /// The app isn't running. This launch uses the app's normal storage.
    @MainActor
    func testGratitudeLinkFromAColdStart() throws {
        let app = launch()
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "gratefulday-widget://today/gratitude")))
        assertReadyToType(app)
    }

    /// Seth's requirement: a tap never overwrites or discards unsaved text.
    /// Each link arrives right after typing, and the text is still there after a relaunch.
    @MainActor
    func testUnsavedTextSurvivesEveryLink() throws {
        AppShellUITests.waitOutMidnight()
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestNoRelays", "-uiTestLinks"]   // the normal store, to relaunch on
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        var expected = ""
        for place in ["wisdom", "affirmation", "gratitude", "unknown"] {
            closeCelebration(app)
            if !app.buttons["today.keyboardDone"].exists { tap("gratitude"); assertReadyToType(app) }
            app.typeText("\(place) ")
            expected += "\(place) "
            tap(place)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertEqual(text(app), expected, "after the \(place) link")
        }
        app.terminate()
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(text(app).trimmingCharacters(in: .whitespaces), expected.trimmingCharacters(in: .whitespaces))
        clear(app)
    }

    /// A sheet on Today, one in Settings and a delete question all stay open,
    /// and the link isn't replayed after they close.
    @MainActor
    func testALinkLeavesAnOpenScreenAlone() throws {
        let app = launch()
        tap("wisdom")
        assertPage("wisdom.passage", app)

        let footer = app.buttons["today.localOnly"]
        for _ in 0..<4 where !footer.isHittable { app.swipeUp() }
        footer.tap()
        XCTAssertTrue(app.staticTexts["privacy.statement"].waitForExistence(timeout: 10))
        for place in ["affirmation", "gratitude"] {
            tap(place)
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(app.staticTexts["privacy.statement"].exists, "the sheet stays open")
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["privacy.statement"].waitForNonExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.buttons["today.keyboardDone"].exists, "not replayed")
        XCTAssertTrue(app.staticTexts["wisdom.passage"].exists, "the card page didn't change")

        app.openTab("Settings")
        app.buttons["settings.account"].tap()
        XCTAssertTrue(app.buttons["account.import"].waitForExistence(timeout: 10))
        app.buttons["account.import"].tap()
        let sheet = app.secureTextFields.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the import sheet")
        tap("affirmation")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(sheet.exists, "the account sheet stays open")
        XCTAssertFalse(app.staticTexts["affirmation.text"].exists)
    }

    @MainActor
    func testALinkNeverAnswersTheDeleteQuestion() throws {
        let app = launch()
        tap("gratitude")
        assertReadyToType(app)
        app.typeText("Keep me")
        app.buttons["today.keyboardDone"].tap()
        closeCelebration(app)
        let delete = app.buttons["today.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        for _ in 0..<4 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let question = app.staticTexts["Delete this reflection? This can't be undone."]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        tap("gratitude")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(question.exists, "still asking")
        XCTAssertFalse(app.buttons["today.keyboardDone"].exists)
        XCTAssertEqual(text(app), "Keep me")
    }

    /// Anything that isn't one of the three places opens Today and stops there.
    @MainActor
    func testAnUnknownLinkOnlyOpensToday() throws {
        let app = launch()
        app.openTab("Settings")
        tap("unknown")
        XCTAssertTrue(app.staticTexts["today.date"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected)
        XCTAssertFalse(app.buttons["today.keyboardDone"].exists)
        XCTAssertEqual(text(app), "")
    }

    /// The largest text pushes the editor far below the card.
    @MainActor
    func testGratitudeLinkAtTheLargestTextSize() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        tap("gratitude")
        assertReadyToType(app)
        // And back up to the card from there.
        tap("affirmation")
        assertPage("affirmation.text", app)
    }

    /// The first reflection's celebration opens once the keyboard is down. A
    /// link would rightly be dropped behind it.
    private func closeCelebration(_ app: XCUIApplication) {
        let keepGoing = app.buttons["celebration.keepGoing"]
        guard !app.buttons["today.keyboardDone"].exists, keepGoing.waitForExistence(timeout: 10) else { return }
        keepGoing.tap()
        XCTAssertTrue(keepGoing.waitForNonExistence(timeout: 10))
    }

    private func clear(_ app: XCUIApplication) {
        if app.buttons["today.keyboardDone"].exists { app.buttons["today.keyboardDone"].tap() }
        closeCelebration(app)
        let delete = app.buttons["today.delete"]
        guard delete.waitForExistence(timeout: 10) else { return }
        for _ in 0..<4 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["today.placeholder"].waitForExistence(timeout: 10))
    }
}
