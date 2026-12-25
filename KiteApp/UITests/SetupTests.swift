import XCTest

final class SetupTests: XCTestCase {
    private func launch(_ practice: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-practice", practice]
        app.launch()
        return app
    }
    private func line(_ app: XCUIApplication, contains text: String) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 15)
    }

    func testFirstRunNeedsOnlyTheHelper() {
        let app = launch("setup")
        XCTAssertTrue(app.buttons["Connect helper"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Ready"].exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)   // no key, nothing to pay
        XCTAssertFalse(app.buttons["Start Kite"].exists)
    }
    func testFaceFollowsStateAndQuestionIsOnScreen() {
        let app = launch("chat")
        XCTAssertTrue(line(app, contains: "Tap Kite to start"))
        app.buttons["Start Kite"].tap()
        XCTAssertTrue(line(app, contains: "I'm listening"))
        XCTAssertTrue(line(app, contains: "Should I tap “Delete chat”?"))
        app.buttons["Stop"].tap()
        XCTAssertTrue(line(app, contains: "Tap Kite to start"))
    }
}
