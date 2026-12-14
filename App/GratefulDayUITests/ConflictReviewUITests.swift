import XCTest

/// D2: on the conflict screen, tapping an option chooses that option, and
/// Done applies it. Runs on the Debug-only `-uiTestConflictFixture`, which
/// covers the app with the real conflict screen for one seeded day (an
/// in-memory store under a throwaway key; no relays) and, after Done, lists
/// what was applied.
final class ConflictReviewUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // Copy (ConflictCopy, SyncCopy.swift) and the fixture's texts.
    private static let keepBoth = "Keep both"
    private static let keepThisIPhone = "Keep this iPhone's"
    private static let keepAccount = "Keep your account's"
    private static let letItStayDeleted = "Let it stay deleted"
    private static let deleteEverywhere = "Delete it everywhere"
    private static let accountText = "Fixture account text"
    private static let iPhoneText = "Fixture iPhone text"
    private static let sharedText = "Fixture shared text"
    private static let chooseOne = "Choose one to continue."
    private static let notKept = "You kept the other version of this day."
    private static let deletedFromAccountReason = "This day was deleted from your account."
    private static let deletedHereReason = "You deleted this day here."

    /// The options, each with its line under them. Deletion days start with
    /// none selected and Done unavailable.
    private static let bothChanged: [(String, String)] = [
        (keepBoth, "Both texts stay on this day as separate notes, your account's first."),
        (keepThisIPhone, "Your account's text goes to Set aside."),
        (keepAccount, "This iPhone's text goes to Set aside."),
    ]
    private static let deletedHere: [(String, String)] = [
        (keepAccount, "This day comes back on this iPhone with your account's text."),
        (deleteEverywhere, "Your account's text goes to Set aside on this iPhone, and this day is deleted from your account."),
    ]
    private static let deletedFromAccount: [(String, String)] = [
        (keepThisIPhone, "This day goes back to your account with what you wrote here."),
        (letItStayDeleted, "What you wrote here goes to Set aside, and this day is removed from this iPhone."),
    ]

    /// What Done should leave for the day.
    private struct Applied {
        var notes: [String]
        var deleted: Bool
        var syncState: String
        var setAside: [String] = []
        var setAsideReason: [String] = []
    }

    // MARK: - §2 both changed

    @MainActor
    func testBothChangedKeepBoth() {
        run("bothChanged", Self.bothChanged, choose: Self.keepBoth,
            Applied(notes: [Self.accountText, Self.iPhoneText], deleted: false, syncState: "localOnly"))
    }

    @MainActor
    func testBothChangedKeepThisIPhone() {
        run("bothChanged", Self.bothChanged, choose: Self.keepThisIPhone,
            Applied(notes: [Self.iPhoneText], deleted: false, syncState: "localOnly",
                    setAside: [Self.accountText], setAsideReason: [Self.notKept]))
    }

    @MainActor
    func testBothChangedKeepAccount() {
        run("bothChanged", Self.bothChanged, choose: Self.keepAccount,
            Applied(notes: [Self.accountText], deleted: false, syncState: "synced",
                    setAside: [Self.iPhoneText], setAsideReason: [Self.notKept]))
    }

    /// A note on both sides appears once, and the line says so.
    @MainActor
    func testKeepBothShowsASharedNoteOnce() {
        var options = Self.bothChanged
        options[0].1 += " Notes that are the same appear once."
        run("sharedNote", options, choose: Self.keepBoth,
            Applied(notes: [Self.sharedText, Self.accountText, Self.iPhoneText], deleted: false, syncState: "localOnly"))
    }

    // MARK: - Deletion days need a choice

    /// Nothing is chosen for the person, Done can't be used, and Not now
    /// closes the screen with the conflict still open.
    @MainActor
    func testDeletionDaysStartWithNoChoiceAndNotNowChangesNothing() {
        for (kind, notes, deleted) in [("deletedHere", [String](), true), ("deletedFromAccount", [Self.iPhoneText], false)] {
            let app = AppShellUITests.app()
            app.launchArguments += ["-uiTestConflictFixture", kind]
            app.launch()
            XCTAssertTrue(app.buttons["conflict.done"].waitForExistence(timeout: 15), kind)
            XCTAssertFalse(app.buttons["conflict.done"].isEnabled, kind)
            screenshot("\(kind)-nothing-chosen", app)
            XCTAssertFalse(app.buttons["conflict.keepBothForAll"].exists, kind)
            app.buttons["conflict.done"].tap()
            XCTAssertFalse(app.staticTexts["fixture.deleted"].waitForExistence(timeout: 2), "\(kind): a tap on Done does nothing")
            app.buttons["conflict.notNow"].tap()
            XCTAssertTrue(app.staticTexts["fixture.deleted"].waitForExistence(timeout: 10), kind)
            XCTAssertEqual(app.staticTexts.matching(identifier: "fixture.dayNote").allElementsBoundByIndex.map { $0.label }, notes, kind)
            XCTAssertEqual(app.staticTexts["fixture.deleted"].label, deleted ? "deleted" : "not deleted", kind)
            XCTAssertEqual(app.staticTexts["fixture.syncState"].label, "conflict", kind)
            XCTAssertEqual(app.staticTexts["fixture.openConflicts"].label, "1", kind)
            app.terminate()
        }
    }

    /// At the largest text size the options, the line and Done can all be
    /// reached, and Done still waits for the choice.
    @MainActor
    func testChoicesWorkAtTheLargestTextSize() {
        for (kind, pick, line) in [
            ("deletedFromAccount", Self.letItStayDeleted, Self.deletedFromAccount[1].1),
            ("sharedNote", Self.keepBoth, Self.bothChanged[0].1 + " Notes that are the same appear once."),
        ] {
            let app = AppShellUITests.app()
            app.launchArguments += ["-uiTestConflictFixture", kind,
                                    "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
            let done = app.buttons["conflict.done"]
            XCTAssertTrue(done.waitForExistence(timeout: 15), kind)
            XCTAssertEqual(done.isEnabled, kind == "sharedNote", kind)
            screenshot("\(kind)-top", app)
            for _ in 0..<8 where !option(pick, app).isHittable { app.swipeUp() }
            option(pick, app).tap()
            XCTAssertTrue(option(pick, app).isSelected, kind)
            let shown = app.staticTexts["conflict.choiceLine"]
            for _ in 0..<8 where !shown.isHittable { app.swipeUp() }
            XCTAssertTrue(shown.isHittable, "\(kind): the line can be reached")
            XCTAssertEqual(shown.label, line, kind)
            screenshot("\(kind)-line", app)
            XCTAssertTrue(done.isHittable, kind)
            done.tap()
            XCTAssertTrue(app.staticTexts["fixture.deleted"].waitForExistence(timeout: 10), "\(kind): Done closed the screen")
            app.terminate()
        }
    }

    // MARK: - §9 deleted here, changed in the account

    @MainActor
    func testDeletedHereKeepAccount() {
        run("deletedHere", Self.deletedHere, choose: Self.keepAccount,
            Applied(notes: [Self.accountText], deleted: false, syncState: "synced"))
    }

    /// With no relays the deletion can only wait to be sent: the day stays
    /// deleted here, unsent (`localOnly`), the account's text in Set aside.
    @MainActor
    func testDeletedHereDeleteEverywhere() {
        run("deletedHere", Self.deletedHere, choose: Self.deleteEverywhere,
            Applied(notes: [], deleted: true, syncState: "localOnly",
                    setAside: [Self.accountText], setAsideReason: [Self.deletedHereReason]))
    }

    // MARK: - §7 deleted from the account, changed here

    @MainActor
    func testDeletedFromAccountKeepThisIPhone() {
        run("deletedFromAccount", Self.deletedFromAccount, choose: Self.keepThisIPhone,
            Applied(notes: [Self.iPhoneText], deleted: false, syncState: "localOnly"))
    }

    @MainActor
    func testDeletedFromAccountLetItStayDeleted() {
        run("deletedFromAccount", Self.deletedFromAccount, choose: Self.letItStayDeleted,
            Applied(notes: [], deleted: true, syncState: "synced",
                    setAside: [Self.iPhoneText], setAsideReason: [Self.deletedFromAccountReason]))
    }

    // MARK: - Steps

    @MainActor
    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Opens the fixture, checks the default, taps every option (each must
    /// become the only one selected, with its line), taps `choose`, presses
    /// Done and checks what was applied.
    @MainActor
    private func run(_ kind: String, _ options: [(String, String)], choose: String, _ expected: Applied,
                     file: StaticString = #filePath, line: UInt = #line) {
        let app = AppShellUITests.app()
        app.launchArguments += ["-uiTestConflictFixture", kind]
        app.launch()
        XCTAssertTrue(app.buttons["conflict.done"].waitForExistence(timeout: 15), "the conflict screen", file: file, line: line)

        let choices = app.buttons.matching(identifier: "conflict.choice")
        XCTAssertEqual(choices.count, options.count, "one button per option", file: file, line: line)
        XCTAssertEqual(choices.allElementsBoundByIndex.map { $0.label }, options.map(\.0), "copy and order", file: file, line: line)
        if kind.hasPrefix("deleted") {
            assertSelected(("", Self.chooseOne), among: options, app, "nothing chosen yet", file: file, line: line)
            XCTAssertFalse(app.buttons["conflict.done"].isEnabled, "Done waits for a choice", file: file, line: line)
        } else {
            assertSelected(options[0], among: options, app, "default", file: file, line: line)
            if kind == "sharedNote" { screenshot("\(kind)-default", app) }
            XCTAssertTrue(app.buttons["conflict.done"].isEnabled, "Keep both is ready", file: file, line: line)
        }

        for pick in options + options.filter({ $0.0 == choose }) {
            option(pick.0, app).tap()
            assertSelected(pick, among: options, app, "after tapping \(pick.0)", file: file, line: line)
            XCTAssertTrue(app.buttons["conflict.done"].isEnabled, "chosen: Done is available", file: file, line: line)
        }

        app.buttons["conflict.done"].tap()
        XCTAssertTrue(app.staticTexts["fixture.deleted"].waitForExistence(timeout: 10), "Done closed the screen", file: file, line: line)
        XCTAssertEqual(app.staticTexts.matching(identifier: "fixture.dayNote").allElementsBoundByIndex.map { $0.label },
                       expected.notes, "the day's text", file: file, line: line)
        XCTAssertEqual(app.staticTexts["fixture.deleted"].label, expected.deleted ? "deleted" : "not deleted", file: file, line: line)
        XCTAssertEqual(app.staticTexts["fixture.syncState"].label, expected.syncState, file: file, line: line)
        XCTAssertEqual(app.staticTexts.matching(identifier: "fixture.setAside").allElementsBoundByIndex.map { $0.label },
                       expected.setAside, "Set aside", file: file, line: line)
        XCTAssertEqual(app.staticTexts.matching(identifier: "fixture.setAsideReason").allElementsBoundByIndex.map { $0.label },
                       expected.setAsideReason, "Set aside reason", file: file, line: line)
        XCTAssertEqual(app.staticTexts["fixture.openConflicts"].label, "0", "the conflict is resolved", file: file, line: line)
    }

    @MainActor
    private func option(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "conflict.choice").matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    @MainActor
    private func assertSelected(_ selected: (String, String), among options: [(String, String)], _ app: XCUIApplication,
                                _ moment: String, file: StaticString, line: UInt) {
        for (title, _) in options {
            XCTAssertEqual(option(title, app).isSelected, title == selected.0,
                           "\(moment): \(title) is \(title == selected.0 ? "" : "not ")selected", file: file, line: line)
        }
        XCTAssertEqual(app.staticTexts["conflict.choiceLine"].label, selected.1, "\(moment): the line", file: file, line: line)
    }
}
