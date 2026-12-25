import XCTest

/// iPad layout check: logs in (if needed) and screenshots the main screens in landscape and
/// portrait, to look at the sidebar-adaptable tab bar and the readable column. Runs on an iPhone
/// too, to check the phone layout stayed as it was.
///
/// `xcodebuild test -only-testing:LarpnetUITests/TabletLayoutUITests ...
///   TEST_RUNNER_LARPNET_TEST_INSTANCE=test.larpnet.pl
///   TEST_RUNNER_LARPNET_TEST_USERNAME=... TEST_RUNNER_LARPNET_TEST_PASSWORD=...`
final class TabletLayoutUITests: XCTestCase {
    func testTabletScreens() throws {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments += ["-has_accepted_terms", "YES"]
        if let instance = env["LARPNET_TEST_INSTANCE"], !instance.isEmpty {
            app.launchArguments += ["-preferred_instance", instance]
        }
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        app.launch()

        let loginButton = app.buttons["Log in"]
        if loginButton.waitForExistence(timeout: 8) {
            shot("Login", app)
            guard let username = env["LARPNET_TEST_USERNAME"], let password = env["LARPNET_TEST_PASSWORD"] else {
                throw XCTSkip("Not logged in; set LARPNET_TEST_USERNAME / LARPNET_TEST_PASSWORD (via TEST_RUNNER_*).")
            }
            loginButton.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            if springboard.buttons["Continue"].waitForExistence(timeout: 5) { springboard.buttons["Continue"].tap() }
            let usernameField = app.webViews.textFields.element(boundBy: 0)
            XCTAssertTrue(usernameField.waitForExistence(timeout: 20), "Login form did not appear")
            usernameField.tap()
            usernameField.typeText(username)
            let passwordField = app.webViews.secureTextFields.element(boundBy: 0)
            passwordField.tap()
            passwordField.typeText(password + "\n")
            let authorize = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Yes', 'Tak'}")).firstMatch
            if authorize.waitForExistence(timeout: 8) { authorize.tap() }
        }

        // The notification permission alert covers the first screen; answer it.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let dontAllow = springboard.buttons["Don’t Allow"]
        if dontAllow.waitForExistence(timeout: 8) { dontAllow.tap() }

        let larpnetTab = tab("Larpnet", app)
        XCTAssertTrue(larpnetTab.waitForExistence(timeout: 30), "Did not reach the logged-in screens")
        sleep(4)
        shot("Larpnet landscape", app)

        for label in ["Chat", "Directory", "More"] {
            let item = tab(label, app)
            if item.waitForExistence(timeout: 5) {
                item.tap()
                sleep(3)
                shot("\(label) landscape", app)
            }
        }

        // A chat conversation, if there is one.
        tab("Chat", app).tap()
        sleep(3)
        let firstRoom = app.cells.firstMatch
        if firstRoom.waitForExistence(timeout: 5) {
            firstRoom.tap()
            sleep(4)
            shot("Chat conversation landscape", app)
        }

        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        tab("Larpnet", app).tap()
        sleep(3)
        shot("Larpnet portrait", app)
    }

    /// A tab: a button in the top tab bar, but a cell's text in the sidebar.
    private func tab(_ label: String, _ app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[label].firstMatch
        return button.exists ? button : app.staticTexts[label].firstMatch
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
