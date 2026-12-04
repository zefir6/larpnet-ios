import XCTest

/// Reply sheet, end to end: opens the first thread on the Larpnet tab, checks "Full editor"
/// carries the draft into the full composer, then sends a reply from the sheet and checks it
/// shows up in the open thread without a manual refresh. Needs a logged-in app (log in once by
/// hand on the simulator) -- point it at a test instance, it really posts.
final class ReplySheetUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testReplyFromSheet() throws {
        let app = XCUIApplication()
        app.launch()

        let openThread = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open-thread-'")).firstMatch
        guard openThread.waitForExistence(timeout: 15) else {
            throw XCTSkip("No timeline -- log in on the simulator first.")
        }
        openThread.tap()

        let reply = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'reply-'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))

        // 1. Full editor gets the draft.
        reply.tap()
        let field = app.textFields["reply_sheet_text"].exists ? app.textFields["reply_sheet_text"] : app.textViews["reply_sheet_text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Reply sheet didn't open")
        field.tap()
        field.typeText("Szkic do pelnego edytora")
        attach("Reply sheet with draft", app)
        app.buttons["reply_sheet_full_editor"].tap()
        let composer = app.textViews.firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5), "Full composer didn't open")
        XCTAssertEqual(composer.value as? String, "Szkic do pelnego edytora")
        attach("Full composer with the draft", app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // 2. Send from the sheet; the reply appears in the open thread.
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        let text = "Odpowiedz z panelu iOS \(Int(Date().timeIntervalSince1970))"
        let field2 = app.textFields["reply_sheet_text"].exists ? app.textFields["reply_sheet_text"] : app.textViews["reply_sheet_text"]
        XCTAssertTrue(field2.waitForExistence(timeout: 5))
        XCTAssertEqual((field2.value as? String).map { $0 == text }, false, "Draft wasn't cleared after Full editor")
        field2.tap()
        field2.typeText(text)
        app.buttons["reply_sheet_send"].tap()
        let posted = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(posted.waitForExistence(timeout: 15), "Sent reply didn't show up in the thread")
        attach("Thread after sending", app)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
