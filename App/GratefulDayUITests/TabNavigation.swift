import XCTest

extension XCUIApplication {
    /// Opens a tab as a test's setup step, not as the thing under test
    /// (P310). A tab tap can be dropped right after launch: on CI run
    /// 47561490258 the Settings tap hit the tab's centre and the app stayed
    /// on Today. Re-tapping a tab is harmless, so this retries once at most,
    /// logs when it does, then asserts the tab is selected.
    func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = tabBars.buttons[name]
        tab.tap()
        if Self.waitUntilSelected(tab) { return }
        print("openTab: \(name) wasn't selected within 10 s; tapping once more (P310)")
        tab.tap()
        XCTAssertTrue(Self.waitUntilSelected(tab), "the \(name) tab is selected", file: file, line: line)
    }

    /// 10 s, because one lookup can take over 2 s on a slow CI machine: with
    /// 3 s this failed while the tab was open (run 49174647144).
    private static func waitUntilSelected(_ tab: XCUIElement) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        return XCTWaiter().wait(for: [selected], timeout: 10) == .completed
    }
}
