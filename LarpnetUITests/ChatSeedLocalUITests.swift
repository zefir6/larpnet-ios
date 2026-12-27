import XCTest

/// Local-only helper (not for CI): logs in as SEED_USER and sends SEED_MESSAGES ("|"-separated)
/// either in the chat list room named SEED_ROOM, or in a 1:1 chat started from SEED_PROFILE's
/// profile (reached by tapping that name in the Larpnet feed). Credentials only from env.
final class ChatSeedLocalUITests: XCTestCase {
    func testSendMessages() throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["SEED_USER"], let password = env["SEED_PASSWORD"], let messages = env["SEED_MESSAGES"] else {
            throw XCTSkip("SEED_* not set")
        }
        let app = XCUIApplication()
        app.launchArguments += ["-has_accepted_terms", "YES", "-AppleLanguages", "(en)", "-preferred_instance", "test.larpnet.pl"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if app.buttons["Log in"].waitForExistence(timeout: 8) {
            app.buttons["Log in"].tap()
            if springboard.buttons["Continue"].waitForExistence(timeout: 5) { springboard.buttons["Continue"].tap() }
            let u = app.webViews.textFields.element(boundBy: 0)
            XCTAssertTrue(u.waitForExistence(timeout: 20))
            u.tap(); u.typeText(user)
            let p = app.webViews.secureTextFields.element(boundBy: 0)
            p.tap(); p.typeText(password + "\n")
            let authorize = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Yes', 'Tak', 'Allow and continue', 'Zezwól i przejdź dalej'}")).firstMatch
            for label in ["Not Now", "Nie teraz"] where springboard.buttons[label].waitForExistence(timeout: 6) { springboard.buttons[label].tap() }
            for label in ["Not Now", "Nie teraz"] where app.buttons[label].exists { app.buttons[label].tap() }
            if authorize.waitForExistence(timeout: 15) { authorize.tap() }
        }
        let larpnet = tab("Larpnet", app)
        XCTAssertTrue(larpnet.waitForExistence(timeout: 30))
        if springboard.buttons["Don’t Allow"].waitForExistence(timeout: 5) { springboard.buttons["Don’t Allow"].tap() }

        if let room = env["SEED_ROOM"], !room.isEmpty {
            tab("Chat", app).tap()
            let cell = app.staticTexts[room].firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 40), "Room \(room) not in chat list")
            cell.tap()
            if env["SEED_LEAVE"] == "1" {
                let info = app.buttons["Info"].firstMatch
                XCTAssertTrue(info.waitForExistence(timeout: 20))
                info.tap()
                let leave = app.buttons["Leave chat"].firstMatch
                XCTAssertTrue(leave.waitForExistence(timeout: 20))
                leave.tap()
                sleep(5)
                return
            }
        } else if let profile = env["SEED_PROFILE"] {
            // Open chat once so this device sets up encryption, then go to the profile.
            tab("Chat", app).tap(); sleep(8)
            tab("Larpnet", app).tap()
            let name = app.staticTexts[profile].firstMatch
            sleep(5)
            for _ in 0..<8 where !(name.exists && name.isHittable) {
                app.swipeUp(velocity: .slow)
                sleep(1)
            }
            XCTAssertTrue(name.waitForExistence(timeout: 10))
            name.tap()
            let chatButton = app.buttons["Chat"].firstMatch
            XCTAssertTrue(chatButton.waitForExistence(timeout: 10))
            // the profile's Chat button, not the tab bar one: pick the last match
            let buttons = app.buttons.matching(identifier: "Chat")
            buttons.element(boundBy: buttons.count - 1).tap()
        }
        let input = app.textViews["chat_message_input"].exists ? app.textViews["chat_message_input"] : app.textFields["chat_message_input"]
        XCTAssertTrue(input.waitForExistence(timeout: 40), "No message input")
        sleep(3)
        for message in messages.split(separator: "|") {
            input.tap()
            input.typeText(String(message))
            app.buttons["Send"].firstMatch.tap()
            sleep(3)
        }
        sleep(5)
        let a = XCTAttachment(screenshot: app.screenshot()); a.lifetime = .keepAlways; add(a)
    }

    private func tab(_ label: String, _ app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[label].firstMatch
        return button.exists ? button : app.staticTexts[label].firstMatch
    }
}
