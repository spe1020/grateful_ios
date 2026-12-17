import XCTest

/// M1 acceptance checks that need the running app.
final class AppShellUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Criterion 1: cold launch lands on Today, with nothing in the way.
    func testColdLaunchLandsOnToday() {
        let app = Self.app()
        app.launch()
        XCTAssertTrue(app.staticTexts["today.date"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected)
        XCTAssertEqual(app.alerts.count, 0, "No permission prompt or alert on launch")
    }

    /// Criterion 3: each tab is reachable in one tap from any other.
    func testEveryTabIsOneTapFromEveryOther() {
        let app = Self.app()
        app.launch()
        let tabs = ["Today", "Calendar", "Settings"]
        for from in tabs {
            for to in tabs where to != from {
                app.tabBars.buttons[from].tap()
                app.tabBars.buttons[to].tap()
                XCTAssertTrue(app.tabBars.buttons[to].isSelected, "\(from) → \(to)")
            }
        }
    }

    /// Criterion 4: Today's date is not truncated at the largest accessibility size.
    func testTodayAtLargestTextSize() {
        let app = Self.app()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let date = app.staticTexts["today.date"]
        XCTAssertTrue(date.waitForExistence(timeout: 10))
        XCTAssertFalse(date.label.isEmpty)
        XCTAssertTrue(date.frame.width <= app.windows.firstMatch.frame.width, "Date fits the screen width")
    }

    /// M2 criterion 7: the pre-account statement is one tap from Today, and in Settings → Privacy.
    func testPreAccountStatementReachableFromTodayAndSettings() {
        let app = Self.app()
        app.launch()
        let footer = app.buttons["today.localOnly"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.label, "On this iPhone only")
        footer.tap()
        XCTAssertTrue(app.staticTexts["privacy.statement"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        app.openTab("Settings")
        app.buttons["settings.privacy"].tap()
        XCTAssertTrue(app.staticTexts["privacy.statement"].waitForExistence(timeout: 5))
    }

    /// P319: Settings has one "Privacy Policy" row that opens the web policy.
    /// The launch argument makes the tap record the URL on screen instead of
    /// leaving the app, so the test checks the destination without Safari.
    func testPrivacyPolicyRowOpensTheWebPolicy() {
        let app = Self.app()
        app.launchArguments.append("-uiTestCaptureOpenURL")
        app.launch()
        app.openTab("Settings")
        let row = app.buttons["settings.privacyPolicy"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the Privacy Policy row is in Settings")
        XCTAssertEqual(row.label, "Privacy Policy")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44, "tap target is at least 44 pt tall")
        XCTAssertTrue(row.isHittable)
        row.tap()
        let opened = app.staticTexts["uitest.openedURL"]
        XCTAssertTrue(opened.waitForExistence(timeout: 5), "the tap asked to open a URL")
        XCTAssertEqual(opened.label, "https://gratefulday.space/privacy")
        XCTAssertEqual(app.state, .runningForeground, "the app didn't leave for Safari")
    }

    /// M2 criterion 4: with protected data available, the journal opens:
    /// Today shows the editor, not the locked state.
    func testJournalOpensOnLaunch() {
        let app = Self.app()
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Unlock your iPhone to open your journal."].exists)
        XCTAssertFalse(app.staticTexts["Your journal couldn't be opened just now. Nothing has been deleted."].exists)
    }

    /// M3 1a: no visible label; the empty editor shows the placeholder and is
    /// named "Today's reflection" for VoiceOver.
    func testEditorPlaceholderAndAccessibilityName() {
        let app = Self.app()
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        XCTAssertEqual(app.staticTexts["today.placeholder"].label, "What are you grateful for today?")
        XCTAssertEqual(editor.label, "Today's reflection")
        XCTAssertFalse(app.staticTexts["Today's reflection"].exists, "no visible label")
    }

    /// M2 criterion 1 / M3 criterion 1: type, kill the app within ~1 s of the
    /// full text showing, relaunch: the text is intact. Then delete it (M3 #4).
    func testTypedTextSurvivesAKillWithinOneSecondThenDelete() {
        // P470: the text is saved under the day it was typed, and Today
        // reopens on the current day, so the two must be the same day.
        Self.waitOutMidnight()
        let app = Self.app()
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        editor.tap()
        let full = "Grateful for the morning light"
        editor.typeText(full)
        // D8 (P208): the text reached the editor before the kill, so missing
        // text after relaunch is a lost save, not lost input.
        // P238: XCUITest can report typing done while the last keystrokes are
        // still being delivered (#59 run 46157669325), so wait for the full
        // text, then assert it exactly. This only checks that it arrived.
        // P462: the app saves at most 0.5 s after an edit, so the 0.9 s count
        // from when the full text is first read. Counted from when typing was
        // reported done, #96 run 49385495089 killed the app about 0.5 s after
        // the last word arrived, and it was lost. With this wait, text
        // missing after relaunch is a real lost save.
        let typed = Date()
        var value = editor.value as? String
        while value != full, Date().timeIntervalSince(typed) < 5 {
            Thread.sleep(forTimeInterval: 0.05)
            value = editor.value as? String
        }
        let appeared = Date()
        print(String(format: "D8-WAIT full text after %.2f s", appeared.timeIntervalSince(typed)))
        XCTAssertEqual(value, full, "typed text is in the editor before the kill")
        Thread.sleep(forTimeInterval: max(0, 0.9 - Date().timeIntervalSince(appeared)))
        print(String(format: "D8-WAIT kill sent %.2f s after the full text", Date().timeIntervalSince(appeared)))
        app.terminate()

        app.launch()
        let reopened = app.textViews["today.editor"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        XCTAssertEqual(reopened.value as? String, "Grateful for the morning light")

        app.buttons["today.delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete this reflection? This can't be undone."].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["today.placeholder"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["today.placeholder"].waitForExistence(timeout: 10), "deletion persisted")
    }

    /// P232: the audit-position guard rejects #56 run 46152640776 attempt
    /// 2's position (footer maxY 777, buttons at 795, contrast misfire) and
    /// accepts the position the passing runs audited (maxY 711). Pure
    /// arithmetic on the logged frames; nothing is launched.
    func testFooterMarginGuardRejectsTheMisfirePosition() {
        XCTAssertFalse(Self.footerClearsTabBarEdge(footerMaxY: 777, barTop: 795), "run 2's audited position")
        XCTAssertFalse(Self.footerClearsTabBarEdge(footerMaxY: 757, barTop: 795), "run 2's overshoot before it")
        XCTAssertTrue(Self.footerClearsTabBarEdge(footerMaxY: 711, barTop: 795), "attempt 1's and main's audited position")
        XCTAssertTrue(Self.footerClearsTabBarEdge(footerMaxY: 671, barTop: 795), "the at-rest end")
        XCTAssertTrue(Self.footerClearsTabBarEdge(footerMaxY: 747, barTop: 795), "exactly the margin")
        XCTAssertFalse(Self.footerClearsTabBarEdge(footerMaxY: 747.5, barTop: 795), "half a point inside the margin")
    }

    /// P333: the at-rest guard passes the at-rest end every run logged
    /// (footer maxY 671, buttons at 795) and fails a footer reaching the
    /// buttons, so a real layout regression can't hide behind the footer
    /// skip. Pure arithmetic; nothing is launched.
    func testFooterAtRestGuardProbesBothSides() {
        XCTAssertTrue(Self.footerClearAtRest(footerMaxY: 671, barTop: 795), "the at-rest end, runs 47597799475 / 47598273344")
        XCTAssertTrue(Self.footerClearAtRest(footerMaxY: 795, barTop: 795), "touching the bar's top")
        XCTAssertFalse(Self.footerClearAtRest(footerMaxY: 795.5, barTop: 795), "half a point under the bar")
        XCTAssertFalse(Self.footerClearAtRest(footerMaxY: 794.7, barTop: 791), "the audit-time frame against the bar's frame")
    }

    /// P330/P333: the footer contrast skip applies only to the footer's own
    /// label, only while its reported frame reaches below the drawn tab bar's
    /// top, and fails closed on anything unreadable. The frames are the ones
    /// logged by runs 47597799475 and 47598273344 (issue at y 750.7, 44 tall,
    /// bar at 791) and by #66's passing run 47597896434 (settled at 667).
    func testFooterContrastSkipProbesBothSides() {
        let label = Self.footerLabel
        let issueFrame = CGRect(x: 16, y: 750.6666666666666, width: 158.66666666666666, height: 44)
        XCTAssertTrue(Self.footerContrastSkips(label: label, frame: issueFrame, barTop: 791), "the misfire frame, 3.7 pt into the bar")
        XCTAssertFalse(Self.footerContrastSkips(label: label, frame: CGRect(x: 16, y: 667, width: 158.67, height: 44), barTop: 791), "the settled position")
        XCTAssertFalse(Self.footerContrastSkips(label: label, frame: CGRect(x: 16, y: 627, width: 158.67, height: 44), barTop: 791), "the at-rest end")
        XCTAssertFalse(Self.footerContrastSkips(label: label, frame: CGRect(x: 16, y: 747, width: 158.67, height: 44), barTop: 791), "exactly touching the bar")
        XCTAssertTrue(Self.footerContrastSkips(label: label, frame: CGRect(x: 16, y: 747.5, width: 158.67, height: 44), barTop: 791), "half a point into the bar")
        XCTAssertFalse(Self.footerContrastSkips(label: "You also wrote today under another account.", frame: issueFrame, barTop: 791), "any other element")
        XCTAssertFalse(Self.footerContrastSkips(label: label, frame: .zero, barTop: 791), "no readable frame")
        XCTAssertFalse(Self.footerContrastSkips(label: label, frame: issueFrame, barTop: nil), "no readable tab bar")
    }

    /// P361: the placeholder skip applies only to contrast, only to
    /// `today.placeholder`, and only when its whole frame is inside the
    /// screen; every other case still fails. The issue frame is the one
    /// logged by #72's run 48192578112; the screen is that run's window.
    /// Pure arithmetic; nothing is launched.
    func testPlaceholderContrastSkipProbesBothSides() {
        let id = Self.placeholderID
        let frame = CGRect(x: 29, y: 596.6666666666666, width: 244.66666666666663, height: 20.33333333333337)
        let screen = CGRect(x: 0, y: 0, width: 402, height: 874)
        XCTAssertTrue(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: frame, screen: screen), "run 48192578112's issue")
        // Other elements' contrast still fails, including the other texts on Today.
        for other in ["", "today.date", "today.editor", "wisdom.passage", "todayCard.label.wisdom", "today.otherAccount", "today.placeholder.other"] {
            XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: other, frame: frame, screen: screen), "id \"\(other)\"")
        }
        // Other issue types on the placeholder still fail.
        for type: XCUIAccessibilityAuditType in [.dynamicType, .textClipped, .hitRegion, .elementDetection, .sufficientElementDescription, .trait, [.contrast, .dynamicType]] {
            XCTAssertFalse(Self.placeholderContrastSkips(type: type, identifier: id, frame: frame, screen: screen), "type \(type.rawValue)")
        }
        // Not entirely on screen, or unreadable: fail closed.
        XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: frame.offsetBy(dx: 0, dy: 870), screen: screen), "below the screen")
        XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: CGRect(x: 29, y: -10, width: 245, height: 20), screen: screen), "straddling the top edge")
        XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: .zero, screen: screen), "no readable frame")
        XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: frame, screen: nil), "no readable screen")
        XCTAssertFalse(Self.placeholderContrastSkips(type: .contrast, identifier: id, frame: frame, screen: .zero), "empty screen")
    }

    /// P415/P468: an audit part counts as still only if every tracked
    /// position could be read before and after, and none changed. Pure
    /// arithmetic; nothing is launched.
    func testStayedStillDecisions() {
        let row = CGRect(x: 16, y: 438.67, width: 370, height: 44), footer = CGRect(x: 16, y: 710.67, width: 158.67, height: 44)
        let movedRow = row.offsetBy(dx: 0, dy: 0.33), movedFooter = footer.offsetBy(dx: 0, dy: -53.67)
        XCTAssertTrue(Self.stayedStill(before: [row, footer], after: [row, footer]))
        XCTAssertFalse(Self.stayedStill(before: [row, footer], after: [movedRow, footer]), "only the row moved")
        XCTAssertFalse(Self.stayedStill(before: [row, footer], after: [row, movedFooter]), "only the footer moved")
        XCTAssertFalse(Self.stayedStill(before: [nil, footer], after: [nil, footer]), "row never readable")
        XCTAssertFalse(Self.stayedStill(before: [row, nil], after: [row, nil]), "footer never readable")
        XCTAssertFalse(Self.stayedStill(before: [row, footer], after: [nil, footer]), "row unreadable after")
        XCTAssertFalse(Self.stayedStill(before: [row, footer], after: [row, nil]), "footer unreadable after")
        XCTAssertFalse(Self.stayedStill(before: [], after: []), "nothing measured")
    }

    /// P462: Today's two audit parts run every type between them, none twice.
    func testTodayAuditPartsCoverEveryType() {
        XCTAssertEqual(Self.settledAudits.union(Self.resizingAudits), .all)
        XCTAssertTrue(Self.settledAudits.isDisjoint(with: Self.resizingAudits))
        for type: XCUIAccessibilityAuditType in [.contrast, .elementDetection, .hitRegion, .sufficientElementDescription, .trait] {
            XCTAssertTrue(Self.settledAudits.contains(type), "type \(type.rawValue)")
        }
    }

    /// P348: the `wisdom.question` Dynamic Type skip applies only to that
    /// audit type and only inside the group's frame, and fails closed. The
    /// issue frame is run 47694249562's; the group frame is illustrative.
    func testWisdomQuestionDynamicTypeSkipProbesBothSides() {
        let question = CGRect(x: 32, y: 258.33, width: 338, height: 90)
        let issue = CGRect(x: 32, y: 258.33333333333326, width: 115, height: 18)
        XCTAssertTrue(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: issue, questionFrame: question), "the reported label, inside the group")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: issue.offsetBy(dx: 0, dy: 200), questionFrame: question), "the same issue outside the group")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: issue.offsetBy(dx: 0, dy: 80), questionFrame: question), "straddling the group's edge")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .contrast, frame: issue, questionFrame: question), "contrast is never skipped here")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .textClipped, frame: issue, questionFrame: question), "nor clipped text")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: .zero, questionFrame: question), "no readable frame")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: issue, questionFrame: nil), "no group on screen")
        XCTAssertFalse(Self.wisdomQuestionDynamicTypeSkips(type: .dynamicType, frame: issue, questionFrame: .zero), "no readable group frame")
    }

    /// Audit M1 L2: system accessibility audit on Today (clipped text,
    /// contrast, missing labels, small hit targets).
    /// P330/P334: it starts from the same Today whatever ran before it,
    /// with an empty journal in a new folder and a guest account
    /// (`-uiTestFreshStore`, Debug only), so no other test's other-account
    /// row or saved text changes the layout it audits.
    /// P417: and it always shows the same day, see `auditedDay`.
    @MainActor
    func testTodayPassesAccessibilityAudit() throws {
        try auditFreshToday(showing: Self.auditedDay)
    }

    /// The same audit with another day's heading and passage.
    @MainActor
    func testTodayPassesAccessibilityAuditOnAnotherDay() throws {
        try auditFreshToday(showing: ShownDay(date: "2026-12-20", heading: "Sunday, December 20", passage: "Frequently consider the connection of all"))
    }

    /// A day Today can be made to show, and how to tell that it does.
    struct ShownDay { let date, heading, passage: String }

    /// P417: where the audit stops Today depends on the day's heading and
    /// passage. With December 15's, 2026, the other-account test had a line
    /// cut by the top edge and no room to clear it, and the plain audit
    /// measured the footer in the tab bar's fade; both failed on correct
    /// code. December 17's leaves room at both ends.
    static let auditedDay = ShownDay(date: "2026-12-17", heading: "Thursday, December 17", passage: "Poisonous insects will not sting him")

    /// Only the heading and the card show `day`. The journal keeps the real day.
    @MainActor
    private func launch(_ app: XCUIApplication, showing day: ShownDay) {
        app.launchArguments += ["-uiTestShownDay", day.date]
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["today.date"].label, day.heading, "the fixed day's heading shows")
        XCTAssertTrue(app.staticTexts["wisdom.passage"].label.hasPrefix(day.passage), "the fixed day's passage shows")
    }

    @MainActor
    private func auditFreshToday(showing day: ShownDay) throws {
        let app = Self.app()
        app.launchArguments.append("-uiTestFreshStore")
        launch(app, showing: day)
        XCTAssertFalse(app.buttons["today.otherAccount"].exists, "fresh store: no other-account row")
        XCTAssertFalse(app.buttons["today.delete"].exists, "fresh store: nothing written today")
        try auditToday(app)
    }

    /// P311: Today's "You also wrote today under another account" row has a
    /// 44 pt tap target and passes the same audit. CI's fresh simulator never
    /// shows the row, so this makes it: connect a new key, write today, sign
    /// out (the reflection stays, under that account). It removes nothing
    /// afterwards (P320: Account → Remove would wipe the whole journal store),
    /// and it works whether or not an earlier run left such a row. Simulator
    /// only, so it can never touch a real journal on a device. It shows the
    /// same day every time (P417), and writes under the real one.
    @MainActor
    func testOtherAccountRowPassesTheAudit() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator only: it writes and signs out of a throwaway account (P320).")
        #endif
        Self.waitOutMidnight()
        let app = Self.app()
        launch(app, showing: Self.auditedDay)
        let editor = app.textViews["today.editor"]
        openAccount(app)
        if app.buttons["account.signOut"].waitForExistence(timeout: 3) {
            // Left over from an earlier run: sign out first.
            app.buttons["account.signOut"].tap()
            app.buttons["signOut.confirm"].tap()
        }
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5))
        app.buttons["account.create"].tap()
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.no"].waitForExistence(timeout: 5))
        app.buttons["backup.no"].tap()
        app.buttons["Continue without backup"].tap()
        if app.buttons["disclosure.notNow"].waitForExistence(timeout: 5) { app.buttons["disclosure.notNow"].tap() }
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5), "connected")

        app.openTab("Today")
        clear(app)
        editor.tap()
        editor.typeText("Written under the first account")
        Self.dismissKeyboard(app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["today.delete"].exists, "saved")

        openAccount(app)
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5))
        app.buttons["account.signOut"].tap()
        app.buttons["signOut.confirm"].tap()
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "signed out")

        app.openTab("Today")
        let row = app.buttons["today.otherAccount"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the other account's reflection shows as a row")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44, "tap target")
        try auditTodayWithOtherAccountRow(app)
    }

    /// P338 Delete account, end to end: connect a key with an iCloud
    /// Keychain backup, write a reflection, delete the account, and check
    /// nothing is left to restore. Runs only under `-uiTestFreshStore`
    /// (a new journal folder and an in-memory Keychain, so no real key,
    /// backup or journal is ever read or deleted), and only on a simulator.
    @MainActor
    func testDeleteAccountDeletesTheKeyBackupAndJournal() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator only: it deletes an account (P338).")
        #endif
        Self.waitOutMidnight()
        let app = Self.app()
        app.launchArguments.append("-uiTestFreshStore")
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        openAccount(app)
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5), "fresh store: a guest")
        app.buttons["account.create"].tap()
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.yes"].waitForExistence(timeout: 5))
        app.buttons["backup.yes"].tap()
        if app.buttons["disclosure.notNow"].waitForExistence(timeout: 5) { app.buttons["disclosure.notNow"].tap() }
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5), "connected")

        app.openTab("Today")
        editor.tap()
        editor.typeText("Delete account test")
        Self.dismissKeyboard(app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["today.delete"].exists, "saved")

        openAccount(app)
        let row = app.buttons["account.remove"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "Delete account")
        row.tap()
        XCTAssertTrue(app.staticTexts["Delete your account?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["remove.unchecked"].exists)
        XCTAssertFalse(app.staticTexts["remove.skipped"].exists)
        XCTAssertTrue(Self.deleteWarning(app).exists)
        XCTAssertTrue(Self.saveKeyFirst(app).exists, "connected, so Advanced is there")
        let step1 = app.buttons["remove.step1"]
        if !step1.isHittable { app.swipeUp() }
        step1.tap()
        let step2 = app.buttons["remove.step2"].firstMatch
        XCTAssertTrue(step2.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Permanently delete your account and 1 reflection?"].exists)
        step2.tap()

        // No Keep/Delete backup question any more: straight back to a guest.
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "a guest again")
        XCTAssertFalse(app.buttons["Keep backup"].exists)
        app.buttons["account.usedBefore"].tap()
        XCTAssertTrue(app.staticTexts["restore.noneYet"].waitForExistence(timeout: 5), "no backup left to restore")
        XCTAssertFalse(app.buttons["restore.backup"].exists)
    }

    /// Signed out, Account has no Advanced section: Delete account still
    /// warns about relays, but doesn't send anyone there.
    @MainActor
    func testDeleteScreenWhenSignedOutDoesNotPointToAdvanced() {
        let app = Self.app()
        app.launchArguments.append("-uiTestFreshStore")
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        openAccount(app)
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5), "fresh store: a guest")
        app.buttons["account.create"].tap()
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.yes"].waitForExistence(timeout: 5))
        app.buttons["backup.yes"].tap()
        if app.buttons["disclosure.notNow"].waitForExistence(timeout: 5) { app.buttons["disclosure.notNow"].tap() }
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5), "connected")
        app.buttons["account.signOut"].tap()
        XCTAssertTrue(app.buttons["signOut.confirm"].waitForExistence(timeout: 5))
        app.buttons["signOut.confirm"].tap()
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "signed out")
        XCTAssertFalse(app.buttons["account.export"].exists)

        app.buttons["account.remove"].tap()
        XCTAssertTrue(app.staticTexts["Delete your account?"].waitForExistence(timeout: 5))
        XCTAssertTrue(Self.deleteWarning(app).exists)
        XCTAssertFalse(Self.saveKeyFirst(app).exists, "no Advanced to go to")
    }

    /// The Delete account screen's line about relays, always shown.
    private static func deleteWarning(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "This iPhone may have the only full copy")).firstMatch
    }

    private static func saveKeyFirst(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "To keep the account, save your journal key")).firstMatch
    }

    /// The Settings tab keeps its pushed Account screen across tab switches.
    private func openAccount(_ app: XCUIApplication) {
        app.openTab("Settings")
        let row = app.buttons["settings.account"]
        if row.waitForExistence(timeout: 2) { row.tap() }
    }

    /// Audit M1 L2 and P59/P140/P146: Today's system audit, run at the
    /// settled end position described below.
    @MainActor
    private func auditToday(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        // Every audit type runs. The only exemptions are P60/P62's
        // contrast skip inside the wisdom card, P333's footer contrast
        // skip while the audit has scrolled the footer into the tab bar,
        // which can never apply at the position the test settled,
        // P348's Dynamic Type skip inside `wisdom.question`, and P361's
        // contrast skip for the editor placeholder.
        guard settleTodayForAudit(app) else { return }
        try auditInTwoParts(app, tracking: [app.staticTexts["today.date"], app.staticTexts[Self.footerLabel].firstMatch])
    }

    /// P462: in two parts, see `resizingAudits`. Between them they run every
    /// type, with the same exemptions. Today must stay still during part 1:
    /// every tracked element readable, and where it was, afterwards.
    @MainActor
    private func auditInTwoParts(_ app: XCUIApplication, tracking tracked: [XCUIElement]) throws {
        for (part, types) in [(1, Self.settledAudits), (2, Self.resizingAudits)] {
            let before = tracked.map { Self.readableFrame($0) }
            print("A11Y-AUDIT-PART \(part)/2 before: tracked=\(before) straddling=\(Self.textsStraddlingTop(app))")
            try app.performAccessibilityAudit(for: types) { issue in
                Self.log(issue)
                if Self.isExemptOnToday(issue, app) { return true }
                // The test stops at this report, so log the position here too.
                print("A11Y-AUDIT-PART \(part)/2 at the report: tracked=\(tracked.map { Self.readableFrame($0) }) straddling=\(Self.textsStraddlingTop(app))")
                if issue.element == nil { self.recordTopEdge(app, part: part) }
                return false
            }
            let after = tracked.map { Self.readableFrame($0) }
            print("A11Y-AUDIT-PART \(part)/2 after: tracked=\(after) straddling=\(Self.textsStraddlingTop(app))")
            if part == 1 {
                XCTAssertTrue(Self.stayedStill(before: before, after: after), "part 1 audited Today where the test settled it")
            }
        }
    }

    /// P462: the audits that resize Today's text. Text clipping does it even
    /// without Dynamic Type, and leaves Today somewhere else (by 129 pt in
    /// run 45734388166). When element detection shared an audit with them, it
    /// sometimes reported "Potentially inaccessible text" with no element
    /// (run 49382493169). The exact cause isn't proven: a line cut by the top
    /// edge isn't enough by itself, because element detection run apart from
    /// them reported nothing with the same line cut in 11 runs. Running these
    /// two last doesn't rule the report out either: part 1 gave it once, with
    /// Today unmoved (P471, run 49425623863). They run last so that every
    /// other audit judges Today where the test settled it.
    static let resizingAudits: XCUIAccessibilityAuditType = [.textClipped, .dynamicType]

    /// Every other audit type.
    static let settledAudits = XCUIAccessibilityAuditType.all.subtracting(resizingAudits)

    /// The exemptions listed in `auditToday`.
    @MainActor
    static func isExemptOnToday(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        isWisdomCardContrastFalsePositive(issue, app)
            || isFooterUnderTabBarContrast(issue, app)
            || isWisdomQuestionDynamicTypeFalsePositive(issue, app)
            || isPlaceholderContrastFalsePositive(issue, app)
    }

    /// P415/P468 (Chief): the Today audit while the "another account" row
    /// shows. When every check ran in one audit, the resizing checks moved
    /// Today during it, and in some runs it then reported this row falsely,
    /// missed a footer that really was pale, or reported "Potentially
    /// inaccessible text" with no element. It now runs in the same two parts
    /// as `auditToday`, tracking the row too, so contrast and element
    /// detection judge Today where the test settled it. There are no repeat
    /// audits, and a report on the row is never set aside: any issue fails,
    /// with the same exemptions as `auditToday`.
    @MainActor
    private func auditTodayWithOtherAccountRow(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        guard settleTodayForAudit(app) else { return }
        let footer = app.staticTexts[Self.footerLabel].firstMatch
        // P333's footer skip must not be able to hide a pale footer at the
        // position part 1 audits.
        XCTAssertFalse(Self.footerContrastSkips(label: footer.label, frame: footer.frame, barTop: Self.drawnTabBarTop(app)),
                       "the footer skip does not apply where Today settled")
        try auditInTwoParts(app, tracking: [app.staticTexts["today.date"], footer, app.buttons[Self.otherAccountID]])
    }

    /// Evidence for an audit report that names no element (P140): the text
    /// near the top edge, and the screen.
    @MainActor
    private func recordTopEdge(_ app: XCUIApplication, part: Int) {
        let near = app.staticTexts.allElementsBoundByIndex.filter(\.exists)
            .filter { $0.frame.maxY > -40 && $0.frame.minY < 80 }
            .map { "\($0.identifier.isEmpty ? "(no id)" : $0.identifier) \($0.frame)" }
        print("A11Y-TOP-EDGE part=\(part)/2 texts=\(near)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Top edge, audit part \(part)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Scrolls Today to its end and settles it there for the audit. Returns
    /// false, with the failure already recorded, if it can't.
    @MainActor
    private func settleTodayForAudit(_ app: XCUIApplication) -> Bool {
        // P59: the audit runs with Today scrolled to its end (its only
        // exemption is P60/P62's, below),
        // where "On this iPhone only" must sit fully above the floating tab
        // bar. The pill is measured by its buttons: `tabBars.firstMatch`'s
        // frame doesn't match what's drawn on iOS 26 (CI run 45301430098).
        let date = app.staticTexts["today.date"]
        let footer = app.staticTexts["On this iPhone only"].firstMatch
        XCTAssertTrue(footer.exists)
        Self.logLayout(app, "at launch")
        let window = app.windows.firstMatch
        Self.scrollToEnd(app)
        Self.logLayout(app, "at the end")
        // P59, checked at rest: at the end of the content, with nothing
        // dragged, the footer sits fully above the tab bar. If it doesn't,
        // that is an app layout defect, not test timing.
        let barTop = Self.tabBarTop(app)
        let atRest = XCTAttachment(screenshot: app.screenshot())
        atRest.name = "Today at rest at the end"
        atRest.lifetime = .keepAlways
        add(atRest)
        guard Self.footerClearAtRest(footerMaxY: footer.frame.maxY, barTop: barTop) else {
            XCTFail("app layout: at the at-rest end of Today the footer (maxY \(footer.frame.maxY)) is under the tab bar (top \(barTop))")
            return false
        }
        // P140: at the very end, a text line can sit half above the top
        // edge (wisdom.author, CI run 45773428298), and the Xcode 26 audit
        // reports a line cut by the screen edge as "Potentially inaccessible
        // text" with no element. Text scrolled partly off the top is normal
        // scroll state, not an app defect, so the audit runs at a settled
        // end position instead: nudge the content back down in small slow
        // drags until no static text straddles y=0. Fail closed if it never
        // settles, rather than auditing a frame that can misfire.
        // P146: a 20 pt nudge once moved the content 144 pt (CI run
        // 46004022373), pushing the footer under the tab bar. A drag's
        // distance doesn't bound the scroll, so each nudge is checked: one
        // that leaves the footer under the bar is undone by scrolling back
        // to the end, and the 12 attempts still bound the loop.
        var settled = Self.textsStraddlingTop(app).isEmpty
        for _ in 0..<12 where !settled {
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: window.frame.height * 0.3))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 20)), withVelocity: .slow, thenHoldForDuration: 0.5)
            Self.waitUntilStill(date)
            print("A11Y-SETTLE date=\(date.frame.minY) footer=\(footer.frame.maxY) barTop=\(barTop) straddling=\(Self.textsStraddlingTop(app))")
            if !Self.footerClearsTabBarEdge(footerMaxY: footer.frame.maxY, barTop: barTop) {
                print("A11Y-SETTLE overshoot: the footer came within \(Self.auditFooterMargin) pt of the tab bar; back to the end")
                Self.scrollToEnd(app)
                continue
            }
            settled = Self.textsStraddlingTop(app).isEmpty
        }
        Self.logLayout(app, "settled for the audit")
        let straddling = Self.textsStraddlingTop(app)
        guard straddling.isEmpty, Self.footerClearsTabBarEdge(footerMaxY: footer.frame.maxY, barTop: barTop) else {
            XCTFail("no position near the end leaves every text line clear of the top edge with the footer \(Self.auditFooterMargin) pt clear of the tab bar (top \(barTop)): footer maxY \(footer.frame.maxY), straddling \(straddling)")
            return false
        }
        XCTAssertLessThan(date.frame.maxY, 0, "the audit still runs with Today scrolled down, content off the top")
        XCTAssertTrue(Self.footerClearsTabBarEdge(footerMaxY: footer.frame.maxY, barTop: Self.tabBarTop(app)), "the footer is fully clear of the tab bar's edge region")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Today at the audited position"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(Self.footerContrastSkips(label: footer.label, frame: footer.frame, barTop: Self.drawnTabBarTop(app)),
                       "the footer skip does not apply at the settled position")
        return true
    }

    /// Audit M3a I2: the accessibility audit at the largest text size, on
    /// Today and on the Calendar.
    @MainActor
    func testAccessibilityAuditAtLargestTextSize() throws {
        let app = Self.app()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        try app.performAccessibilityAudit { issue in
            Self.isBehindTabBar(issue, app)
        }
        app.openTab("Calendar")
        XCTAssertTrue(app.staticTexts["calendar.month"].waitForExistence(timeout: 10))
        try app.performAccessibilityAudit { issue in
            Self.isBehindTabBar(issue, app)
        }
    }

    /// M3 criteria 5 and 6: writing today marks today in the calendar and
    /// updates the counts; future days are unavailable.
    /// P377 (spec §10 criteria 8, 13): on a new journal, the first
    /// reflection shows the strip, and the day-one sheet only once the
    /// keyboard is down. Fresh store: no real journal is read or written.
    @MainActor
    func testFirstReflectionShowsStripThenDayOneSheet() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Runs only on a simulator (fresh store).")
        #endif
        let app = Self.app()
        app.launchArguments.append("-uiTestFreshStore")
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["today.streak"].exists, "hidden on an empty journal")
        editor.tap()
        editor.typeText("First one")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.buttons["celebration.keepGoing"].exists, "never while typing")
        let strip = app.descendants(matching: .any)["today.streak"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertEqual(strip.label, "1 day streak. Done today.")
        app.buttons["today.keyboardDone"].tap()
        let title = app.staticTexts["celebration.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "You planted the seed")
        app.buttons["celebration.keepGoing"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2))
        // Shown once: editing again shows nothing.
        editor.tap()
        editor.typeText(" more")
        app.buttons["today.keyboardDone"].tap()
        XCTAssertFalse(app.buttons["celebration.keepGoing"].waitForExistence(timeout: 3))
    }

    func testCalendarMarksTodayAfterWriting() {
        Self.waitOutMidnight()
        let app = Self.app()
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        editor.tap()
        editor.typeText("Calendar check")
        Self.dismissKeyboard(app)
        Thread.sleep(forTimeInterval: 1)

        app.openTab("Calendar")
        let todayCell = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Today' AND label CONTAINS 'Reflection written'")).firstMatch
        XCTAssertTrue(todayCell.waitForExistence(timeout: 10))
        let monthCount = app.staticTexts["calendar.monthCount"]
        XCTAssertTrue(monthCount.label.hasSuffix("this month"), monthCount.label)
        XCTAssertNotEqual(monthCount.label, "No reflections this month")
        let future = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Unavailable'")).firstMatch
        if future.exists { XCTAssertFalse(future.isEnabled) }

        // Tapping today goes to Today.
        todayCell.tap()
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected)
        clear(app)
    }

    /// M4 criteria 1–2: today's wisdom shows above the editor, and
    /// "Reflect on this" pins the question without touching the entry.
    func testReflectOnThisPinsTheQuestionAndInsertsNothing() {
        let app = Self.app()
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        TodayCardUITests.showWisdom(app)
        XCTAssertTrue(app.staticTexts["wisdom.passage"].exists)
        let question = app.descendants(matching: .any)["wisdom.question"].label
        XCTAssertFalse(question.isEmpty)
        app.buttons["wisdom.reflect"].tap()
        let pinned = app.staticTexts["today.pinnedQuestion"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        XCTAssertTrue(question.contains(pinned.label) || pinned.label == question)
        XCTAssertTrue(app.staticTexts["today.placeholder"].exists, "the entry is still empty")
        XCTAssertEqual((editor.value as? String) ?? "", "")
        app.buttons["today.unpin"].tap()
        XCTAssertFalse(pinned.exists)
    }

    /// M4 criterion 4: a first reflection can be saved within 30 seconds of
    /// launch, with no account step and no permission prompt.
    func testFirstReflectionWithinThirtySeconds() {
        let app = Self.app()
        app.launch()
        // The clock starts once the app is open (M4: "first reflection within
        // 30 s of opening the app"). `launch()` also includes XCUITest
        // terminating the previous test's instance and starting its automation
        // session, which took 2–49 s on CI runners on both main and #14 and
        // isn't the app (Chief P26). The 30 s limit is unchanged.
        let start = Date()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        editor.tap()
        editor.typeText("Thirty seconds")
        Self.dismissKeyboard(app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.alerts.count, 0, "no permission prompt")
        XCTAssertTrue(app.buttons["today.delete"].exists, "saved")
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
        clear(app)
    }

    /// Prep F1/F4/F2/F7: create a journal key (always confirmed), decline the
    /// backup (one extra confirmation), then sign out: the journal stays.
    func testCreateKeyDeclineBackupThenSignOutKeepsTheJournal() {
        let app = Self.app()
        app.launch()
        let editor = app.textViews["today.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        clear(app)
        editor.tap()
        editor.typeText("Kept after sign-out")
        Self.dismissKeyboard(app)
        Thread.sleep(forTimeInterval: 1)

        app.openTab("Settings")
        XCTAssertTrue(app.buttons["settings.account"].waitForExistence(timeout: 10), "Settings is showing")
        app.buttons["settings.account"].tap()
        if app.buttons["account.signOut"].waitForExistence(timeout: 3) {
            // Left over from an earlier run: sign out first.
            app.buttons["account.signOut"].tap()
            app.buttons["signOut.confirm"].tap()
        }
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "restore comes first")
        app.buttons["account.create"].tap()
        XCTAssertTrue(app.staticTexts["Make a new journal key?"].waitForExistence(timeout: 5))
        app.buttons["Make a new key"].tap()

        XCTAssertTrue(app.buttons["backup.no"].waitForExistence(timeout: 5), "the backup offer follows")
        XCTAssertTrue(app.buttons["backup.yes"].exists)
        app.buttons["backup.no"].tap()
        app.buttons["Continue without backup"].tap()

        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5))
        app.buttons["account.signOut"].tap()
        XCTAssertTrue(app.staticTexts["signOut.noBackup"].waitForExistence(timeout: 5), "warns: no backup")
        app.buttons["signOut.confirm"].tap()
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "signed out")

        app.openTab("Today")
        XCTAssertEqual(app.textViews["today.editor"].value as? String, "Kept after sign-out", "the journal stays")
        clear(app)
    }

    /// P55: name the element behind an audit failure in the CI log. Never
    /// ignores the issue: it only prints it before the audit fails.
    @MainActor
    private static func log(_ issue: XCUIAccessibilityAuditIssue) {
        let element = issue.element.map { "\($0.elementType.rawValue) id=\"\($0.identifier)\" label=\"\($0.label)\" frame=\($0.frame)" } ?? "nil"
        print("A11Y-AUDIT-ISSUE type=\(issue.auditType.rawValue) compact=\"\(issue.compactDescription)\" detail=\"\(issue.detailedDescription)\" element=\(element)")
    }

    /// P60/P62 (Chief): Apple's contrast audit sometimes reports dark text on
    /// the cream wisdom card although it is 11.54:1. CI run 45312897251 hit
    /// "Reflect on this", and run 45320442017 also hit "Carry it with you", a
    /// child of a `.combine` group the audit reported with `id=""`. Every
    /// text in `WisdomCard` is `GDColor.foreground` on the card's
    /// `GDColor.secondary` fill (`WisdomCard.swift`), the pair
    /// `ColorContrastTests` computes from the tokens. So only a `.contrast`
    /// issue whose element lies entirely inside the card's frame, read now,
    /// is skipped, and each skip is printed. Matching is by frame because a
    /// child identifier inside `.combine` never surfaces as its own element.
    /// Fails closed: no card, no element or an empty frame (an element that
    /// no longer resolves) fails the issue,
    /// and so does any other issue type, or contrast anywhere else.
    @MainActor
    private static func isWisdomCardContrastFalsePositive(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        guard issue.auditType == .contrast, let element = issue.element else { return false }
        // The cream surface is now drawn by the Today card (todayCard), which
        // holds the Wisdom page; fall back to the old wisdom.card frame.
        let todayCard = app.descendants(matching: .any)["todayCard"].firstMatch
        let card = todayCard.exists ? todayCard : app.descendants(matching: .any)["wisdom.card"].firstMatch
        guard card.exists else { return false }
        let cardFrame = card.frame, issueFrame = element.frame
        guard !cardFrame.isEmpty, !issueFrame.isEmpty, cardFrame.contains(issueFrame) else { return false }
        print("A11Y-AUDIT-SKIPPED P62 type=\(issue.auditType.rawValue) id=\"\(element.identifier)\" label=\"\(element.label)\" frame=\(issueFrame) card=\(cardFrame)")
        return true
    }

    /// Drags in the left margin, where nothing can be pressed, until the
    /// date stops moving: the end of Today's content.
    ///
    /// P462: on a freshly started simulator the first drag can do nothing,
    /// which looks like the end (run 49390037978, two jobs). So while Today
    /// is still where it started, up to `maxExtraDrags` more are tried. If it
    /// never moves, this returns as before, and the caller's check fails.
    /// P469: no extra drags when Today already started at its end, which
    /// the footer shows: readable, and clear of the tab bar's edge region.
    @MainActor
    static func scrollToEnd(_ app: XCUIApplication) {
        let date = app.staticTexts["today.date"]
        let window = app.windows.firstMatch
        let started = date.frame
        var moves = 0, extraDrags = 0
        while moves < 4 {
            let before = date.frame
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: window.frame.height * 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -400)))
            waitUntilStill(date)
            if date.frame != before {
                moves += 1
                continue
            }
            guard before == started, extraDrags < maxExtraDrags, !isAtEnd(app) else { break }
            extraDrags += 1
            print("A11Y-SCROLL Today hasn't moved from \(started.minY); extra drag \(extraDrags)/\(maxExtraDrags)")
        }
    }

    static let maxExtraDrags = 3

    /// P469: Today is at its end. The footer is the last thing on Today, so
    /// it's there when the footer is readable and clear of the tab bar's
    /// edge region; unreadable means not at the end.
    @MainActor
    static func isAtEnd(_ app: XCUIApplication) -> Bool {
        guard let footer = readableFrame(app.staticTexts[footerLabel].firstMatch) else { return false }
        return footerClearsTabBarEdge(footerMaxY: footer.maxY, barTop: tabBarTop(app))
    }

    /// P140: the static texts cut by the top edge of the screen.
    @MainActor
    static func textsStraddlingTop(_ app: XCUIApplication) -> [String] {
        app.staticTexts.allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY < 0 && $0.frame.maxY > 0 }
            .map { "\($0.identifier.isEmpty ? "(no id)" : $0.identifier) \($0.frame)" }
    }

    /// P232: how far the footer's whole frame must stay above the tab bar's
    /// buttons when the Today audit runs. The floating bar's shadow and
    /// scroll-edge fade reach above its buttons: #56 run 46152640776
    /// attempt 2 audited the footer with maxY 777, 18 pt above the buttons
    /// (795), its frame's bottom rows were tinted (249,248,246) and the
    /// contrast audit failed, although the text measures 5.40:1 on plain
    /// background (Audit 3727bde0). Passing runs audit it 84 pt above. 48 pt
    /// is more than twice the 18 pt that failed, and still leaves 36 pt
    /// over the usual 84 pt position for a nudge to land in.
    static let auditFooterMargin: CGFloat = 48

    /// P232: the footer is clear of the tab bar's edge region, not just
    /// above its buttons.
    static func footerClearsTabBarEdge(footerMaxY: CGFloat, barTop: CGFloat) -> Bool {
        footerMaxY <= barTop - auditFooterMargin
    }

    /// The top of the drawn tab bar, taken from its buttons (P59).
    @MainActor
    static func tabBarTop(_ app: XCUIApplication) -> CGFloat {
        app.tabBars.firstMatch.buttons.allElementsBoundByIndex.map(\.frame.minY).min() ?? app.windows.firstMatch.frame.maxY
    }

    /// P59 evidence: the frames that decide whether the footer clears the
    /// floating tab bar.
    @MainActor
    static func logLayout(_ app: XCUIApplication, _ moment: String) {
        let bar = app.tabBars.firstMatch
        let buttons = bar.buttons.allElementsBoundByIndex.map { "\($0.label)=\($0.frame)" }.joined(separator: " ")
        print("A11Y-LAYOUT \(moment): window=\(app.windows.firstMatch.frame) tabBar=\(bar.frame) tabButtons=[\(buttons)] date=\(app.staticTexts["today.date"].frame) footerText=\(app.staticTexts["On this iPhone only"].firstMatch.frame) footerButton=\(app.buttons["today.localOnly"].frame)")
    }

    /// Waits (up to 10 s) until `element` keeps the same frame for half a
    /// second, so the audit never measures a scroll still settling.
    static func waitUntilStill(_ element: XCUIElement) {
        var last = element.frame
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            let now = element.frame
            if now == last { return }
            last = now
        }
    }

    /// The privacy footer's visible text on Today.
    static let footerLabel = "On this iPhone only"

    /// P333 guard: at the at-rest end of Today, the footer's whole frame is
    /// above the tab bar's buttons (P59).
    static func footerClearAtRest(footerMaxY: CGFloat, barTop: CGFloat) -> Bool {
        footerMaxY <= barTop
    }

    /// The drawn top of the floating tab bar, from its frame (791 in every
    /// run above; its buttons start 4 pt lower, at 795). Nil when the frame
    /// can't be read, so the skip fails closed.
    @MainActor
    static func drawnTabBarTop(_ app: XCUIApplication) -> CGFloat? {
        let bar = app.tabBars.firstMatch
        guard bar.exists, !bar.frame.isEmpty else { return nil }
        return bar.frame.minY
    }

    /// P330/P333 (Chief): the audit sometimes scrolls Today itself after the
    /// test has settled it. In runs 47597799475 and 47598273344 the footer
    /// was settled at y 667–711 and the contrast issue reported it at
    /// 750.7–794.7, 3.7 pt into the tab bar, where the audit measures it
    /// against the bar's edge. #66's run 47597896434 audited the identical
    /// settled layout and raised nothing. Only a contrast issue whose
    /// element is the footer, read with a non-empty frame reaching below the
    /// drawn bar's top, is skipped; everything else fails.
    static func footerContrastSkips(label: String, frame: CGRect, barTop: CGFloat?) -> Bool {
        guard label == footerLabel, let barTop, !frame.isEmpty else { return false }
        return frame.maxY > barTop
    }

    /// P348: the audit has reported "Dynamic Type font sizes are partially
    /// unsupported" for "Carry it with you" (run 47694249562, id "", 18 pt),
    /// a `.subheadline` text that scales, inside the `.combine` group
    /// `wisdom.question`, the same id-less child pattern as P60–P62. Only the
    /// Dynamic Type type is skipped, only for a frame inside that group's
    /// frame, and anything unreadable fails closed.
    static func wisdomQuestionDynamicTypeSkips(type: XCUIAccessibilityAuditType, frame: CGRect, questionFrame: CGRect?) -> Bool {
        guard type == .dynamicType, let questionFrame, !questionFrame.isEmpty, !frame.isEmpty else { return false }
        return questionFrame.contains(frame)
    }

    @MainActor
    private static func isWisdomQuestionDynamicTypeFalsePositive(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        guard issue.auditType == .dynamicType, let element = issue.element else { return false }
        let question = app.descendants(matching: .any)["wisdom.question"].firstMatch
        let questionFrame = question.exists ? question.frame : nil
        guard wisdomQuestionDynamicTypeSkips(type: issue.auditType, frame: element.frame, questionFrame: questionFrame) else { return false }
        print("A11Y-AUDIT-SKIPPED P348 type=\(issue.auditType.rawValue) id=\"\(element.identifier)\" label=\"\(element.label)\" frame=\(element.frame) question=\(questionFrame.map { "\($0)" } ?? "nil")")
        return true
    }

    @MainActor
    private static func isFooterUnderTabBarContrast(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        guard issue.auditType == .contrast, let element = issue.element else { return false }
        let barTop = drawnTabBarTop(app)
        guard footerContrastSkips(label: element.label, frame: element.frame, barTop: barTop) else { return false }
        print("A11Y-AUDIT-SKIPPED P333 type=\(issue.auditType.rawValue) label=\"\(element.label)\" frame=\(element.frame) barTop=\(barTop.map { "\($0)" } ?? "nil")")
        return true
    }

    /// The editor placeholder's accessibility identifier (TodayView).
    static let placeholderID = "today.placeholder"

    /// P361 (Chief): Apple's contrast audit reported the empty editor's
    /// placeholder, "What are you grateful for today?", in #72's run
    /// 48192578112 (frame 29, 597, 245×20). The audit's own element crop
    /// holds only rgb(117,99,87) on white, 5.71:1, matching the tokens
    /// (`GDColor.mutedForeground` on `GDColor.card`, 5.68:1, pinned by
    /// `ColorContrastTests.testPlaceholderColoursReachAA`). The same screen
    /// raised nothing on main, #66 and #70 that night. So only a `.contrast`
    /// issue whose element is `today.placeholder`, with a non-empty frame
    /// lying entirely inside the Today screen's (window's) frame, is
    /// skipped. Fails closed: any other issue type, any other element, an
    /// empty frame or an unreadable screen frame fails the issue.
    static func placeholderContrastSkips(type: XCUIAccessibilityAuditType, identifier: String,
                                         frame: CGRect, screen: CGRect?) -> Bool {
        guard type == .contrast, identifier == placeholderID,
              let screen, !screen.isEmpty, !frame.isEmpty else { return false }
        return screen.contains(frame)
    }

    @MainActor
    private static func isPlaceholderContrastFalsePositive(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        guard let element = issue.element else { return false }
        let window = app.windows.firstMatch
        let screen: CGRect? = window.exists ? window.frame : nil
        guard placeholderContrastSkips(type: issue.auditType, identifier: element.identifier,
                                       frame: element.frame, screen: screen) else { return false }
        print("A11Y-AUDIT-SKIPPED P361 type=\(issue.auditType.rawValue) id=\"\(element.identifier)\" label=\"\(element.label)\" frame=\(element.frame) screen=\(screen.map { "\($0)" } ?? "nil")")
        return true
    }

    /// The "You also wrote today under another account." row (TodayView).
    static let otherAccountID = "today.otherAccount"

    /// P415: every position could be read before and after, and none changed.
    static func stayedStill(before: [CGRect?], after: [CGRect?]) -> Bool {
        !before.isEmpty && !before.contains(nil) && before == after
    }

    /// The element's frame, or nil when it can't be read.
    @MainActor
    static func readableFrame(_ element: XCUIElement) -> CGRect? {
        guard element.exists else { return nil }
        let frame = element.frame
        return frame.isEmpty ? nil : frame
    }

    /// At the largest text sizes, scrolled content passes under the
    /// translucent tab bar, and the audit's screenshot then measures text
    /// against the bar's blur. Only that contrast case is skipped; every
    /// other issue, and contrast anywhere else on screen, still fails.
    @MainActor
    private static func isBehindTabBar(_ issue: XCUIAccessibilityAuditIssue, _ app: XCUIApplication) -> Bool {
        guard issue.auditType == .contrast, let element = issue.element else { return false }
        return element.frame.intersects(app.tabBars.firstMatch.frame)
    }

    /// Done on the keyboard, then wait until the keyboard has gone: a tab tap
    /// made while it is still animating away can be dropped (#23 CI run
    /// 45205166133, Chief P54). A wait for a known state, not a retry.
    /// Key export §1.3/§1.7: the Advanced row appears once connected, opens
    /// Screen 1 with Prep's copy, and Cancel goes back. Nothing here
    /// authenticates, so no key is read. Signs out after.
    func testExportRowOpensScreen1AndCancelGoesBack() {
        let app = Self.app()
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        app.openTab("Settings")
        XCTAssertTrue(app.buttons["settings.account"].waitForExistence(timeout: 10))
        app.buttons["settings.account"].tap()
        if app.buttons["account.signOut"].waitForExistence(timeout: 3) {
            app.buttons["account.signOut"].tap()
            app.buttons["signOut.confirm"].tap()
        }
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["account.export"].exists, "not offered while signed out")
        app.buttons["account.create"].tap()
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.no"].waitForExistence(timeout: 5))
        app.buttons["backup.no"].tap()
        app.buttons["Continue without backup"].tap()

        let row = app.buttons["account.export"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "offered once connected")
        row.tap()
        XCTAssertTrue(app.staticTexts["Your journal key is your account"].waitForExistence(timeout: 5))
        // Seth P165: the Save Password bullet is on Screen 1 (literal, so
        // removing it from the copy fails here too).
        let savePassword = app.staticTexts["If your browser offers to save your private key as a password, choose Not Now."]
        if !savePassword.exists { app.swipeUp() }
        XCTAssertTrue(savePassword.waitForExistence(timeout: 5), "Save Password bullet shown")
        XCTAssertTrue(app.buttons["export.show"].exists)
        XCTAssertFalse(app.staticTexts["export.key"].exists, "no key on Screen 1")
        app.buttons["export.cancel"].tap()
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5), "back on Account")

        app.buttons["account.signOut"].tap()
        app.buttons["signOut.confirm"].tap()
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "signed out")
    }

    static func dismissKeyboard(_ app: XCUIApplication) {
        app.buttons["today.keyboardDone"].tap()
        let gone = NSPredicate(format: "count == 0")
        let wait = XCTNSPredicateExpectation(predicate: gone, object: app.keyboards)
        XCTAssertEqual(XCTWaiter().wait(for: [wait], timeout: 10), .completed, "the keyboard went away")
        // P377: a first reflection in a journal holds the day-one sheet until
        // the keyboard is down. Acks persist across runs, so it may or may
        // not show here; close it when it does.
        let keepGoing = app.buttons["celebration.keepGoing"]
        if keepGoing.waitForExistence(timeout: 2) { keepGoing.tap() }
    }

    /// P55: a test that writes today and then looks for "Today" fails when
    /// the date changes in between (CI run 45292710132 typed at 23:59:51 UTC
    /// and looked at 00:00:12). Close to midnight, start after it instead.
    /// The app and this runner share the simulator's time zone.
    static func waitOutMidnight(margin: TimeInterval = 300) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = Date()
        guard let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0),
                                               matchingPolicy: .nextTime) else { return }
        let left = midnight.timeIntervalSince(now)
        if left < margin { Thread.sleep(forTimeInterval: left + 2) }
    }

    /// Every UI test runs with no relays (Chief P48): a pass ends unresolved,
    /// so nothing reaches the network and no sheet appears by itself.
    static func app(relays: String = "-uiTestNoRelays") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append(relays)
        return app
    }

    /// Spec A, on purpose: with relays that answer "nothing here", connecting
    /// a new key brings up the disclosure sheet once the backup offer closes,
    /// and Not now leaves the journal local. Signs out after.
    func testConnectingAnAccountBringsUpTheDisclosureSheet() {
        let app = Self.app(relays: "-uiTestEmptyRelays")
        app.launch()
        XCTAssertTrue(app.textViews["today.editor"].waitForExistence(timeout: 10))
        app.openTab("Settings")
        app.buttons["settings.account"].tap()
        if app.buttons["account.signOut"].waitForExistence(timeout: 3) {
            // Left over from an earlier run: sign out first.
            app.buttons["account.signOut"].tap()
            app.buttons["signOut.confirm"].tap()
            XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5))
            app.terminate()
            app.launch()
            app.openTab("Settings")
            app.buttons["settings.account"].tap()
        }
        XCTAssertTrue(app.buttons["account.create"].waitForExistence(timeout: 5))
        app.buttons["account.create"].tap()
        app.buttons["Make a new key"].tap()
        XCTAssertTrue(app.buttons["backup.no"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["disclosure.heading"].exists, "the sheet waits for the backup offer")
        app.buttons["backup.no"].tap()
        app.buttons["Continue without backup"].tap()

        // With #20 a pass starts when the account connects; before it, at the
        // next return to the foreground. Either way, the sheet comes up.
        if !app.staticTexts["disclosure.heading"].waitForExistence(timeout: 5) {
            XCUIDevice.shared.press(.home)
            app.activate()
        }
        XCTAssertTrue(app.staticTexts["disclosure.heading"].waitForExistence(timeout: 15), "the spec A sheet")
        app.buttons["disclosure.notNow"].tap()
        // Not now: nothing is published (the empty relays reject every event
        // anyway, and UITestRelaysTests checks that no rejection counts as an
        // acknowledgement), and the screen underneath can be used again.
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["account.signOut"].isHittable, "the sheet is gone")
        XCTAssertTrue(app.tabBars.buttons["Today"].isHittable)
        app.buttons["account.signOut"].tap()
        app.buttons["signOut.confirm"].tap()
        XCTAssertTrue(app.buttons["account.usedBefore"].waitForExistence(timeout: 5), "signed out")
    }

    /// Delete today's reflection if there is one, so tests start empty.
    private func clear(_ app: XCUIApplication) {
        let delete = app.buttons["today.delete"]
        guard delete.exists else { return }
        delete.tap()
        app.buttons["Delete"].tap()
        _ = app.staticTexts["today.placeholder"].waitForExistence(timeout: 5)
    }
}
