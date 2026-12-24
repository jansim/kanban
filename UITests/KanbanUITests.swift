import XCTest

/// Walks through the app once, on a temporary board. Runs on iOS and macOS.
final class KanbanUITests: XCTestCase {
    @MainActor
    func testCardFromCreationToArchive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["KANBAN_TEMPORARY_BOARD"] = "1"
        app.launch()

        // Two cards in a row.
        press(app.buttons["Add card to To Do"])
        let newCard = app.textFields["New Card"]
        XCTAssert(newCard.waitForExistence(timeout: 10))
        newCard.typeText("Plan the trip\n")
        XCTAssert(card("Plan the trip", in: app).waitForExistence(timeout: 10))
        app.textFields["New Card"].typeText("Water the plants\n")
        XCTAssert(card("Water the plants", in: app).waitForExistence(timeout: 10))

        // A link and to-dos.
        press(card("Plan the trip", in: app))
        let link = app.textFields["Add a link"].exists ? app.textFields["Add a link"] : app.textFields["Link"]
        focus(link, in: app)
        link.typeText("example.com/trip")
        let todo = app.textFields["Add a to-do"].exists ? app.textFields["Add a to-do"] : app.textFields["New to-do"]
        focus(todo, in: app)
        todo.typeText("Book a train\n")
        todo.typeText("Pack\n")
        press(app.buttons["Book a train"])
        screenshot("Card")
        press(app.buttons["Done"].firstMatch)
        XCTAssert(card("1 of 2 to-dos done", in: app).waitForExistence(timeout: 10))
        screenshot("Board")

        // A custom column.
        press(app.buttons["New Column"].firstMatch)
        let name = app.textFields["Column Name"]
        XCTAssert(name.waitForExistence(timeout: 10))
        name.typeText("Later\n")
        XCTAssert(app.buttons["Add card to Later"].waitForExistence(timeout: 10))
        screenshot("Column")

        // Archive and restore.
        #if os(iOS)
        app.scrollViews.firstMatch.swipeRight()
        app.scrollViews.firstMatch.swipeRight()
        #endif
        press(card("Plan the trip", in: app))
        press(app.buttons["archive-card"])
        XCTAssert(card("Plan the trip", in: app).waitForNonExistence(timeout: 10))
        press(app.buttons["Archive"].firstMatch)
        XCTAssert(app.buttons["Restore"].waitForExistence(timeout: 10))
        screenshot("Archive")
        press(app.buttons["Restore"])
        press(app.buttons["Done"].firstMatch)
        XCTAssert(card("Plan the trip", in: app).waitForExistence(timeout: 10))
    }

    /// A card, by text in its (combined) label.
    @MainActor
    private func card(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func press(_ element: XCUIElement) {
        XCTAssert(element.waitForExistence(timeout: 10), "\(element) is missing")
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// Presses a text field, again if the keyboard doesn't show up: slow simulators sometimes miss it.
    @MainActor
    private func focus(_ field: XCUIElement, in app: XCUIApplication) {
        press(field)
        #if os(iOS)
        if !app.keyboards.firstMatch.waitForExistence(timeout: 10) { field.tap() }
        #endif
    }

    @MainActor
    private func screenshot(_ name: String) {
        #if os(macOS)
        let image = XCUIApplication().windows.firstMatch.screenshot()
        #else
        let image = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
