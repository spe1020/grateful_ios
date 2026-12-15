import XCTest

/// Today card (Prep spec 2026-11-23, Readers P275 §b): one card, Wisdom,
/// Affirmation, then Daily Readers.
final class TodayCardUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        // Leave Today on Wisdom for the other suites.
        let app = XCUIApplication()
        if app.state == .runningForeground { TodayCardUITests.showWisdom(app) }
    }

    @MainActor
    private func launch(largestText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        // Its own empty journal and no account (P334), so a sheet or a row
        // left by another run can't cover or move the card.
        app.launchArguments += ["-uiTestFreshStore", "-uiTestNoRelays"]
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        TodayCardUITests.showWisdom(app)
        return app
    }

    /// On screen inside the card, not only in the accessibility tree (which
    /// follows the selection even if the pager were scrolled elsewhere).
    private func isShownInCard(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        let card = app.descendants(matching: .any)["todayCard"].frame
        let f = element.frame
        return f.minX >= card.minX - 1 && f.maxX <= card.maxX + 1
    }

    private func onWisdom(_ app: XCUIApplication) -> Bool {
        let passage = app.staticTexts["wisdom.passage"]
        guard passage.waitForExistence(timeout: 3), !app.staticTexts["affirmation.text"].exists,
              !app.staticTexts["readers.passage"].exists else { return false }
        Thread.sleep(forTimeInterval: 0.5)   // let a paging scroll settle
        return isShownInCard(passage, app)
    }

    private func onAffirmation(_ app: XCUIApplication) -> Bool {
        let text = app.staticTexts["affirmation.text"]
        guard text.waitForExistence(timeout: 3), !app.staticTexts["wisdom.passage"].exists,
              !app.staticTexts["readers.passage"].exists else { return false }
        Thread.sleep(forTimeInterval: 0.5)
        return isShownInCard(text, app)
    }

    private func onReaders(_ app: XCUIApplication) -> Bool {
        let text = app.staticTexts["readers.passage"]
        guard text.waitForExistence(timeout: 3), !app.staticTexts["wisdom.passage"].exists,
              !app.staticTexts["affirmation.text"].exists else { return false }
        Thread.sleep(forTimeInterval: 0.5)
        return isShownInCard(text, app)
    }

    @MainActor
    private func cardHeight(_ app: XCUIApplication) -> CGFloat {
        app.descendants(matching: .any)["todayCard"].frame.height
    }

    /// The gap between the card and the editor. The card takes each page's
    /// own height (item 10), so the editor follows its bottom edge.
    @MainActor
    private func editorGap(_ app: XCUIApplication) -> CGFloat {
        app.textViews["today.editor"].frame.minY - app.descendants(matching: .any)["todayCard"].frame.maxY
    }

    /// The start of the page is on screen, not scrolled off the top.
    @MainActor
    private func pageStartIsOnScreen(_ id: String, _ app: XCUIApplication) -> Bool {
        let y = app.staticTexts["todayCard.label.\(id)"].frame.minY
        return y >= 0 && y < app.windows.firstMatch.frame.maxY
    }

    /// Scrolls the dots into view first: a coordinate tap lands wherever the
    /// dots are, even under the tab bar. On 12/6 the card's content made
    /// Today taller, the dots sat at y 790–812 behind the tab bar, and the
    /// tap opened Calendar instead (P321, run 47584464905).
    private func tapDot(_ index: Int, of count: Int, _ app: XCUIApplication) {
        Self.scrollToDots(app)
        app.descendants(matching: .any)["todayCard.dots"]
            .coordinate(withNormalizedOffset: CGVector(dx: (CGFloat(index) + 0.5) / CGFloat(count), dy: 0.5)).tap()
    }

    /// Brings the dots well inside the window, clear of the tab bar. How far
    /// down they sit depends on the day's content and the text size.
    private func scrollToDots(_ app: XCUIApplication) { Self.scrollToDots(app) }

    private static func scrollToDots(_ app: XCUIApplication) {
        let dots = app.descendants(matching: .any)["todayCard.dots"]
        for _ in 0..<8 where !app.windows.firstMatch.frame.insetBy(dx: 0, dy: 100).contains(dots.frame) {
            if dots.frame.minY < app.windows.firstMatch.frame.midY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
    }

    /// Back to the Wisdom page with the first dot.
    static func showWisdom(_ app: XCUIApplication) {
        let dots = app.descendants(matching: .any)["todayCard.dots"]
        guard dots.exists, (dots.value as? String)?.hasPrefix("Daily Wisdom") != true else { return }
        scrollToDots(app)
        dots.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / 3, dy: 0.5)).tap()
    }

    enum SwipeDirection { case left, right }

    /// P348: a page swipe that should change the page, retried once if the
    /// page didn't change (CI run 47694249562 dropped one swipe right). Every
    /// retry is logged as TODAYCARD-SWIPE-RETRY; if retries show up on two or
    /// more CI runs, it isn't a dropped swipe and must be reported. Swipes
    /// that must not change the page (no wrap-around) are never retried.
    private func swipe(_ pager: XCUIElement, _ direction: SwipeDirection, to page: String, _ app: XCUIApplication,
                       arrived: (XCUIApplication) -> Bool) -> Bool {
        let once = { direction == .left ? pager.swipeLeft() : pager.swipeRight() }
        once()
        if arrived(app) { return true }
        print("TODAYCARD-SWIPE-RETRY test=\(name) direction=\(direction) to=\(page) dots=\(app.descendants(matching: .any)["todayCard.dots"].value as? String ?? "nil")")
        once()
        return arrived(app)
    }

    /// Criteria 1, 3 and 6: swipe moves one page and doesn't wrap, dots
    /// switch page, the card resizes and the editor follows it, "Reflect on this" is on Wisdom only.
    @MainActor
    func testSwipeAndDotsChangePageAndResizeTheCard() {
        let app = launch()
        XCTAssertTrue(onWisdom(app))
        XCTAssertTrue(app.staticTexts["todayCard.label.wisdom"].exists)
        XCTAssertEqual(app.staticTexts["todayCard.label.wisdom"].label, "Daily Wisdom")
        XCTAssertTrue(app.buttons["wisdom.reflect"].exists)
        let gap = editorGap(app), wisdomHeight = cardHeight(app)
        let pager = app.scrollViews["todayCard.pager"]

        XCTAssertTrue(swipe(pager, .left, to: "affirmation", app) { onAffirmation($0) })
        XCTAssertEqual(app.staticTexts["todayCard.label.affirmation"].label, "Daily Affirmation")
        XCTAssertFalse(app.staticTexts["affirmation.text"].label.isEmpty)
        XCTAssertFalse(app.buttons["wisdom.reflect"].exists, "Reflect on this is on Wisdom only")
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5, "the editor follows the card")
        XCTAssertLessThan(cardHeight(app), wisdomHeight, "the card shrinks to the affirmation")

        XCTAssertTrue(swipe(pager, .left, to: "readers", app) { onReaders($0) })
        XCTAssertEqual(app.staticTexts["todayCard.label.readers"].label, "Daily Readers")
        XCTAssertFalse(app.staticTexts["readers.passage"].label.isEmpty)
        XCTAssertTrue(app.staticTexts["readers.attribution"].label.hasPrefix("— "))
        XCTAssertFalse(app.buttons["wisdom.reflect"].exists)
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5, "the editor follows the card")

        pager.swipeLeft()
        XCTAssertTrue(onReaders(app), "no wrap-around past the last page")
        XCTAssertTrue(swipe(pager, .right, to: "affirmation", app) { onAffirmation($0) })
        XCTAssertTrue(swipe(pager, .right, to: "wisdom", app) { onWisdom($0) })
        pager.swipeRight()
        XCTAssertTrue(onWisdom(app), "no wrap-around before the first page")
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5)
        XCTAssertEqual(cardHeight(app), wisdomHeight, accuracy: 0.5)

        tapDot(1, of: 3, app)
        XCTAssertTrue(onAffirmation(app))
        tapDot(2, of: 3, app)
        XCTAssertTrue(onReaders(app))
        tapDot(0, of: 3, app)
        XCTAssertTrue(onWisdom(app))
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5)
        XCTAssertEqual(cardHeight(app), wisdomHeight, accuracy: 0.5)
    }

    /// Criterion 2: VoiceOver gets one page control, adjustable like
    /// UIPageControl (swipe up/down, or its "Show …" actions), so a page swipe
    /// is never needed, and only the page on screen is read. XCUITest can't
    /// adjust a non-slider on iOS; the step itself is a unit test
    /// (`TodayCardTests.testAdjustStepsOnePageWithoutWrapping`).
    @MainActor
    func testVoiceOverPageControlAndOnlyTheVisiblePageIsRead() {
        let app = launch()
        let dots = app.descendants(matching: .any)["todayCard.dots"]
        XCTAssertEqual(dots.label, "Card page")
        XCTAssertEqual(dots.value as? String, "Daily Wisdom, 1 of 3")
        XCTAssertFalse(app.staticTexts["affirmation.text"].exists, "the hidden page isn't read")
        XCTAssertFalse(app.staticTexts["readers.passage"].exists, "the hidden page isn't read")
        tapDot(1, of: 3, app)
        XCTAssertTrue(onAffirmation(app))
        XCTAssertEqual(dots.value as? String, "Daily Affirmation, 2 of 3")
        XCTAssertFalse(app.buttons["wisdom.reflect"].exists, "the hidden page isn't reachable")
        tapDot(2, of: 3, app)
        XCTAssertTrue(onReaders(app))
        XCTAssertEqual(dots.value as? String, "Daily Readers, 3 of 3")
        tapDot(0, of: 3, app)
        XCTAssertTrue(onWisdom(app))
        XCTAssertEqual(dots.value as? String, "Daily Wisdom, 1 of 3")
    }

    /// Item 10 at the largest accessibility text size: the dots sit far down
    /// a tall page, and changing page from there brings the new page's start
    /// on screen. Clipped text at this size is covered by
    /// `AppShellUITests.testAccessibilityAuditAtLargestTextSize`
    /// (an audit here, on both pages, timed out locally).
    @MainActor
    func testPageStartIsOnScreenAtLargestTextSize() {
        let app = launch(largestText: true)
        let gap = editorGap(app), wisdomHeight = cardHeight(app)
        tapDot(1, of: 3, app)
        XCTAssertTrue(onAffirmation(app))
        XCTAssertTrue(pageStartIsOnScreen("affirmation", app), "\(app.staticTexts["todayCard.label.affirmation"].frame)")
        XCTAssertLessThan(cardHeight(app), wisdomHeight)
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5)
        tapDot(2, of: 3, app)
        XCTAssertTrue(onReaders(app))
        XCTAssertTrue(pageStartIsOnScreen("readers", app), "\(app.staticTexts["todayCard.label.readers"].frame)")
        tapDot(0, of: 3, app)
        XCTAssertTrue(onWisdom(app))
        XCTAssertTrue(pageStartIsOnScreen("wisdom", app), "\(app.staticTexts["todayCard.label.wisdom"].frame)")
        XCTAssertEqual(cardHeight(app), wisdomHeight, accuracy: 0.5)
        XCTAssertEqual(editorGap(app), gap, accuracy: 0.5)
    }

    /// Criterion 7: within a day, the page viewed last is kept across a relaunch.
    @MainActor
    func testPageIsKeptAcrossRelaunchWithinTheDay() {
        // P470: across midnight Today starts on the first page again.
        AppShellUITests.waitOutMidnight()
        let app = launch()
        tapDot(2, of: 3, app)
        XCTAssertTrue(onReaders(app))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        XCTAssertTrue(onReaders(app), "kept after relaunch")
        TodayCardUITests.showWisdom(app)
        XCTAssertTrue(onWisdom(app))
    }

    /// Readers B1/B5 and spec items 3, 6 and 8: Settings shows one slider per
    /// tradition, read by name with 0 as "Off"; a change moves the pick, and
    /// Reset returns every slider to 80.
    @MainActor
    func testReadingPreferencesInSettings() {
        let app = launch()
        app.openTab("Settings")
        let stoic = app.sliders["readers.weight.Stoic"]
        // Swipe until the whole slider group is on screen: List builds rows
        // lazily, so the last tradition doesn't exist until it scrolls in
        // (the Privacy Policy row, P319, pushed it past a Stoic-only stop).
        let islamic = app.sliders["readers.weight.Islamic"]
        for _ in 0..<6 where !(stoic.isHittable && islamic.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(stoic.waitForExistence(timeout: 5))
        for t in ["Christian", "Stoic", "Buddhist", "Taoist", "Jewish", "Islamic"] {
            XCTAssertTrue(app.sliders["readers.weight.\(t)"].exists, t)
            XCTAssertEqual(app.sliders["readers.weight.\(t)"].label, t)
        }
        XCTAssertEqual(stoic.value as? String, "80")
        stoic.adjust(toNormalizedSliderPosition: 0)
        XCTAssertEqual(stoic.value as? String, "Off")
        // P310: it stays where the finger lifted. On CI run 47561490258 a
        // late render put 40 back after the slider had reached 5.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(stoic.value as? String, "Off", "still Off a moment later")
        let reset = app.buttons["readers.reset"]
        for _ in 0..<4 where !reset.isHittable { app.swipeUp(velocity: .slow) }
        reset.tap()
        XCTAssertEqual(app.sliders["readers.weight.Stoic"].value as? String, "80")
        app.openTab("Today")
    }
}
