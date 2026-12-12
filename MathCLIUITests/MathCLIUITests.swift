import XCTest

final class MathCLIUITests: XCTestCase {
    @MainActor
    func testCommandsTypingAndBookmarks() {
        let app = launchCalculator()
        hit(app, "Keyboard")
        let field = app.textFields["CalculatorInput"]
        let command = "add 2 3 | multiply 4"
        field.typeText(command)
        let typed = expectation(for: NSPredicate(format: "value == %@", command), evaluatedWith: field)
        wait(for: [typed], timeout: 10)
        XCTAssertTrue(app.staticTexts["Preview"].waitForExistence(timeout: 8))
        capture("14-keyboard")
        hit(app, "ExecuteButton")
        let result = app.buttons["LatestResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(result.label.contains("20"))
        hit(app, "LatestResult")
        hit(app, "BookmarkResult")
        hit(app, "CloseSheet")
        hit(app, "History")
        let bookmarks = app.buttons["Bookmarks"].firstMatch
        XCTAssertTrue(bookmarks.waitForExistence(timeout: 5))
        bookmarks.tap()
        XCTAssertTrue(app.staticTexts["20"].exists)
        capture("15-bookmark")
    }

    @MainActor
    func testLibraryPinsAndAppliesExample() {
        let app = launchCalculator()
        if app.buttons["ToggleScience"].exists {
            hit(app, "ToggleScience")
            capture("16-science")
            hit(app, "ToggleScience")
        }
        hit(app, "OpenLibrary")
        let search = app.textFields["SearchCommands"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("sqrt")
        hit(app, "Command.sqrt")
        hit(app, "PinCommand")
        hit(app, "UseExample")
        let value = app.textFields["CalculatorInput"].value as? String
        XCTAssertTrue(value?.contains("sqrt") == true)
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].waitForExistence(timeout: 6))
        hit(app, "OpenLibrary")
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testNotebookDraftSurvivesSwitching() {
        let app = launchCalculator()
        hit(app, "Key.6")
        hit(app, "Notebooks")
        hit(app, "NewNotebook")
        let prompt = app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 6))
        prompt.textFields.firstMatch.typeText("Work")
        prompt.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["Notebooks"].waitForExistence(timeout: 6))
        XCTAssertFalse((app.textFields["CalculatorInput"].value as? String) == "6")
        hit(app, "Key.2")
        hit(app, "Notebooks")
        capture("17-notebooks")
        hit(app, "Notebook.Scratchpad")
        XCTAssertEqual(app.textFields["CalculatorInput"].value as? String, "6")
    }
}
