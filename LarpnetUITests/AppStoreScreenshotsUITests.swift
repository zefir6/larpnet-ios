import XCTest

/// App Store screenshots. Logs in as a demo account and walks the main screens. At each screen
/// it writes a request file into SHOT_DIR and waits until the host script (which takes the shot
/// with `xcrun simctl io screenshot`, so landscape comes out uncropped) deletes it.
///
/// Env (via TEST_RUNNER_*): LARPNET_TEST_INSTANCE, LARPNET_TEST_USERNAME, LARPNET_TEST_PASSWORD,
/// SHOT_DIR, SHOT_LANG (pl|en). Credentials only from env, never in this file.
final class AppStoreScreenshotsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var pl: Bool { env["SHOT_LANG"] == "pl" }

    func testAppStoreScreens() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        let lang = pl ? "pl" : "en"
        app.launchArguments += ["-has_accepted_terms", "YES",
                                "-AppleLanguages", "(\(lang))", "-AppleLocale", pl ? "pl_PL" : "en_US"]
        if let instance = env["LARPNET_TEST_INSTANCE"], !instance.isEmpty {
            app.launchArguments += ["-preferred_instance", instance]
        }
        let iPad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = .portrait
        _ = iPad
        app.launch()
        try logInIfNeeded(app)

        let larpnet = tab("Larpnet", app)
        XCTAssertTrue(larpnet.waitForExistence(timeout: 30), "Did not reach the logged-in screens")
        dismissNotificationAlert()
        larpnet.tap()
        // The organiser's post -> thread with comments.
        let post = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Zapisy na'")).firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 30), "Feed did not load")
        dismissNotificationAlert()
        sleep(4)
        shot("01-larpnet")
        if post.exists {
            post.tap()
            sleep(5)
            shot("02-thread")
            let author = app.staticTexts["Kraina Mgieł LARP"].firstMatch
            if author.waitForExistence(timeout: 3) {
                author.tap()
                sleep(5)
                shot("03-profile")
            }
        }

        let chat = tab(pl ? "Czat" : "Chat", app)
        if chat.waitForExistence(timeout: 5) {
            chat.tap()
            sleep(8)
            shot("04-chat-list")
            let room = app.staticTexts["Zofia Wrzos"].firstMatch
            if room.waitForExistence(timeout: 5) {
                room.tap()
                sleep(6)
                shot("05-chat")
            }
        }

        let home = tab(pl ? "Strona główna" : "Home", app)
        if home.waitForExistence(timeout: 5) {
            home.tap()
            sleep(6)
            shot("06-home")
        }

        let bell = app.buttons[pl ? "Powiadomienia" : "Notifications"].firstMatch
        if bell.waitForExistence(timeout: 5) {
            bell.tap()
            sleep(5)
            shot("07-notifications")
        }
    }

    private func dismissNotificationAlert() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Don’t Allow", "Nie pozwalaj"] where springboard.buttons[label].waitForExistence(timeout: 4) {
            springboard.buttons[label].tap()
        }
    }

    private func logInIfNeeded(_ app: XCUIApplication) throws {
        let loginButton = app.buttons[pl ? "Zaloguj się" : "Log in"]
        guard loginButton.waitForExistence(timeout: 8) else { return }
        guard let username = env["LARPNET_TEST_USERNAME"], let password = env["LARPNET_TEST_PASSWORD"] else {
            throw XCTSkip("Not logged in; set LARPNET_TEST_USERNAME / LARPNET_TEST_PASSWORD (via TEST_RUNNER_*).")
        }
        loginButton.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Continue", "Kontynuuj"] where springboard.buttons[label].waitForExistence(timeout: 10) {
            springboard.buttons[label].tap()
        }
        let usernameField = app.webViews.textFields.element(boundBy: 0)
        XCTAssertTrue(usernameField.waitForExistence(timeout: 40), "Login form did not appear")
        usernameField.tap()
        usernameField.typeText(username)
        let passwordField = app.webViews.secureTextFields.element(boundBy: 0)
        passwordField.tap()
        passwordField.typeText(password + "\n")
        let authorize = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Yes', 'Tak', 'Allow and continue', 'Zezwól i przejdź dalej'}")).firstMatch
            for label in ["Not Now", "Nie teraz"] where springboard.buttons[label].waitForExistence(timeout: 6) { springboard.buttons[label].tap() }
            for label in ["Not Now", "Nie teraz"] where app.buttons[label].exists { app.buttons[label].tap() }
        if authorize.waitForExistence(timeout: 15) { authorize.tap() }
    }

    /// A tab: a button in the tab bar, but a cell's text in the iPad sidebar.
    private func tab(_ label: String, _ app: XCUIApplication) -> XCUIElement {
        let barButton = app.tabBars.buttons[label].firstMatch
        if barButton.exists { return barButton }
        let sidebar = app.staticTexts[label].firstMatch
        return sidebar.exists ? sidebar : app.buttons[label].firstMatch
    }

    /// Asks the host script for a screenshot and waits until it is taken.
    private func shot(_ name: String) {
        guard let dir = env["SHOT_DIR"] else { return }
        let request = URL(fileURLWithPath: dir).appendingPathComponent("request")
        try? name.write(to: request, atomically: true, encoding: .utf8)
        for _ in 0..<40 where FileManager.default.fileExists(atPath: request.path) {
            usleep(250_000)
        }
    }
}
