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
        if !Self.waitUntilSelected(tab) {
            print("openTab: the \(name) tab tap was dropped; tapping once more (P310)")
            tab.tap()
        }
        XCTAssertTrue(Self.waitUntilSelected(tab), "the \(name) tab is selected", file: file, line: line)
    }

    private static func waitUntilSelected(_ tab: XCUIElement) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        return XCTWaiter().wait(for: [selected], timeout: 3) == .completed
    }
}
