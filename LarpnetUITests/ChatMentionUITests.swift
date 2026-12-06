import XCTest

/// Chat reply focus and @mentions, end to end (tracker #19/#20): opens the "Test odznaki" room
/// (or the first chat), picks Reply on a message and checks the message box has the keyboard,
/// then types "@", picks the first suggestion and sends. Needs a logged-in app on a test
/// instance -- it really sends a message.
final class ChatMentionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testReplyFocusesAndMentionSends() throws {
        let app = XCUIApplication()
        app.launch()

        let chatTab = app.tabBars.buttons["Chat"]
        guard chatTab.waitForExistence(timeout: 15) else { throw XCTSkip("No tab bar -- log in on the simulator first.") }
        chatTab.tap()
        // The tab may come back with the last room still open; then go back to the list first.
        let input = app.descendants(matching: .any)["chat_message_input"]
        if input.waitForExistence(timeout: 3) {
            app.navigationBars.buttons.firstMatch.tap()
        }
        let room = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test odznaki'")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout: 20), "No 'Test odznaki' room")
        room.tap()

        XCTAssertTrue(input.waitForExistence(timeout: 15))
        let message = app.staticTexts["Siodma"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 15), "Message 'Siodma' not on screen")
        attach("Room", app)

        // 1. Reply puts the keyboard on the message box.
        message.press(forDuration: 1.0)
        let reply = app.buttons["Reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "No keyboard after Reply")
        XCTAssertTrue((input.value(forKey: "hasKeyboardFocus") as? Bool) ?? false, "Message box not focused after Reply")
        attach("After Reply", app)

        // 2. "@" offers the room's people; a pick goes into the text.
        input.typeText("Hej @uk")
        let suggestion = app.buttons["mention_suggestion"].firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "No mention suggestions")
        attach("Suggestions", app)
        suggestion.tap()
        input.typeText("wzmianka z iOS")
        let typed = input.value as? String ?? ""
        XCTAssertTrue(typed.hasPrefix("Hej @") && typed.contains(" wzmianka") && !typed.hasPrefix("Hej @ukwzmianka"), "Unexpected text: \(typed)")
        app.buttons["Send"].tap()

        let sent = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'wzmianka z iOS'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "Sent message didn't show up")
        attach("Sent", app)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
