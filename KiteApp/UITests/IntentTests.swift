import XCTest

/// Runs "Start Kite" the way the phone does, from outside the app.
/// Needs a shortcut named "Start Kite" in the simulator's Shortcuts app: New Shortcut, search "Kite", add "Start Kite".
final class IntentTests: XCTestCase {
    func testShortcutWakesKiteInTheBackground() throws {
        continueAfterFailure = false
        let kite = XCUIApplication(), shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        kite.launchArguments = ["-practice", "chat"]; kite.launch()
        XCTAssertTrue(kite.buttons["Start Kite"].waitForExistence(timeout: 10))
        XCUIDevice.shared.system.open(URL(string: "shortcuts://run-shortcut?name=Start%20Kite")!)
        XCTAssertTrue(shortcuts.wait(for: .runningForeground, timeout: 10))
        guard shortcuts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start Kite'")).firstMatch.waitForExistence(timeout: 5) else {
            throw XCTSkip("Add the “Start Kite” shortcut first.")
        }
        sleep(6)   // Shortcuts takes a few seconds to start one in the simulator
        XCTAssertEqual(kite.state, .runningBackground, "Kite shouldn't pull the user out of their app")

        // Its Stop button is only in the Dynamic Island if Kite could wake there.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.037)).press(forDuration: 1.2)
        let stop = springboard.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap(); sleep(2)
        kite.activate()
        XCTAssertTrue(kite.buttons["Start Kite"].waitForExistence(timeout: 5))
        XCTAssertFalse(kite.buttons["Stop"].isEnabled)
    }
}
