import XCTest

final class MathCLIUITests: XCTestCase {
    @MainActor
    private func chooseLibraryPage(_ name: String, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) {
        // Query the picker directly. An app-wide button query also snapshots
        // every command in the library before synthesizing the tap.
        let page = app.segmentedControls.firstMatch.buttons[name].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), name, file: file, line: line)
        page.tap()
        // Let the picker finish switching before querying the entire sheet.
        // Otherwise XCTest can still be traversing 307 outgoing command rows.
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: page)
        wait(for: [selected], timeout: 10)
    }

    @MainActor
    private func promptForTyping(in app: XCUIApplication) -> XCUIElement {
        hit(app, "Keyboard")
        let toggle = app.buttons["Keyboard"]
        let typing = expectation(for: NSPredicate(format: "label == %@", "Show keypad"), evaluatedWith: toggle)
        wait(for: [typing], timeout: 12)
        // The system presents the first-use keyboard tip outside the
        // keyboard accessibility subtree on some simulator images.
        let keyboardTip = app.buttons["Continue"].firstMatch
        if keyboardTip.waitForExistence(timeout: 2), keyboardTip.isHittable { keyboardTip.tap() }
        // The first keyboard can still be animating on a fresh simulator.
        // Confirm the prompt is on screen and explicitly focus it before typing.
        let field = app.textFields["CalculatorInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(field.isHittable)
        field.tap()
        XCTAssertEqual(toggle.label, "Show keypad")
        return field
    }

    @MainActor
    func testCommandsTypingAndBookmarks() {
        let app = launchCalculator()
        let field = promptForTyping(in: app)
        let command = "add 2 3 | multiply 4"
        field.typeText(command)
        let typed = expectation(for: NSPredicate(format: "value == %@", command), evaluatedWith: field)
        wait(for: [typed], timeout: 10)
        XCTAssertTrue(app.staticTexts["Preview"].waitForExistence(timeout: 8))
        if app.windows.firstMatch.frame.height >= 750 {
            XCTAssertTrue(app.staticTexts["StepResult.0"].waitForExistence(timeout: 4))
        }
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
    func testKeyboardShortcutsEditTheSelection() {
        let app = launchCalculator()
        let field = promptForTyping(in: app)
        field.typeText("144")
        let typed = expectation(for: NSPredicate(format: "value == %@", "144"), evaluatedWith: field)
        wait(for: [typed], timeout: 10)
        if #available(iOS 18.0, *) {
            // Double-tap the first digit to select the whole numeric word.
            let start = field.coordinate(withNormalizedOffset: .zero)
            start.withOffset(CGVector(dx: 10, dy: field.frame.height / 2)).doubleTap()
            hit(app, "Insert.(")
            let wrapped = expectation(for: NSPredicate(format: "value == %@", "(144)"), evaluatedWith: field)
            wait(for: [wrapped], timeout: 10)
        }
        hit(app, "Insert.|")
        field.typeText("sqrt")
        hit(app, "ExecuteButton")
        let result = app.buttons["LatestResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 7))
        XCTAssertTrue(result.label.contains("12"))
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
        search.typeText("sqrt\n")
        let complete = expectation(for: NSPredicate(format: "value == %@", "sqrt"), evaluatedWith: search)
        wait(for: [complete], timeout: 10)
        hit(app, "Command.sqrt")
        hit(app, "PinCommand")
        hit(app, "UseExample")
        let value = app.textFields["CalculatorInput"].value as? String
        XCTAssertTrue(value?.contains("sqrt") == true)
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].waitForExistence(timeout: 6))
        hit(app, "OpenLibrary")
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.waitForExistence(timeout: 5))
        hit(app, "Featured.sqrt")
        capture("46-command")
        hit(app, "ContinueCommand")
        XCTAssertEqual(app.textFields["CalculatorInput"].value as? String, "sqrt ans")
    }

    @MainActor
    func testFreeGuidedCalculationAndLockedPack() {
        let app = launchCalculator()
        hit(app, "OpenLibrary")
        chooseLibraryPage("Recipes", in: app)
        XCTAssertTrue(app.buttons["NewRecipe"].waitForExistence(timeout: 6))
        capture("18-packs")
        hit(app, "Pack.Everyday")
        hit(app, "Recipe.Split evenly")
        XCTAssertTrue(app.buttons["ApplyRecipe"].waitForExistence(timeout: 6))
        capture("19-recipe")
        let people = app.steppers["PeopleStepper"].firstMatch
        XCTAssertTrue(people.waitForExistence(timeout: 6))
        let amount = app.staticTexts["RecipePreview"]
        people.buttons["PeopleStepper-Increment"].tap()
        let splitFive = expectation(for: NSPredicate(format: "label CONTAINS %@", "16.8"), evaluatedWith: amount)
        wait(for: [splitFive], timeout: 8)
        capture("39-adjusted")
        people.buttons["PeopleStepper-Decrement"].tap()
        let splitFour = expectation(for: NSPredicate(format: "label CONTAINS %@", "21"), evaluatedWith: amount)
        wait(for: [splitFour], timeout: 8)
        hit(app, "ApplyRecipe")
        hit(app, "ExecuteButton")
        let answer = app.buttons["LatestResult"]
        XCTAssertTrue(answer.waitForExistence(timeout: 6))
        XCTAssertTrue(answer.label.contains("21"))
        hit(app, "OpenLibrary")
        chooseLibraryPage("Recipes", in: app)
        hit(app, "Pack.Geometry")
        XCTAssertTrue(app.staticTexts["PlanHeading"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ApplyRecipe"].exists)
    }

    @MainActor
    func testSaveAndUseAPersonalRecipe() {
        let app = launchCalculator()
        hit(app, "OpenLibrary")
        chooseLibraryPage("Recipes", in: app)
        hit(app, "NewRecipe")
        let name = app.textFields["RecipeName"]
        XCTAssertTrue(name.waitForExistence(timeout: 7))
        name.tap()
        name.typeText("Double")
        let formula = app.descendants(matching: .any)["RecipeFormula"].firstMatch
        formula.tap()
        formula.typeText("{value} * 2")
        hit(app, "SaveRecipe")
        hit(app, "PersonalRecipe.Double")
        let input = app.textFields["RecipeField.value"]
        XCTAssertTrue(input.waitForExistence(timeout: 7))
        input.tap()
        input.typeText("24")
        let apply = app.buttons["ApplyRecipe"]
        XCTAssertTrue(apply.isHittable)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(apply.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        capture("47-personal")
        hit(app, "ApplyRecipe")
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].waitForExistence(timeout: 7))
        XCTAssertTrue(app.buttons["LatestResult"].label.contains("48"))
    }

    @MainActor
    func testSaveAndReuseANamedValue() {
        let app = launchCalculator()
        hit(app, "Key.7")
        hit(app, "ExecuteButton")
        hit(app, "LatestResult")
        hit(app, "NameResult")
        let field = app.textFields["VariableName"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        let tip = app.buttons["Continue"].firstMatch
        if tip.waitForExistence(timeout: 2), tip.isHittable { tip.tap() }
        field.tap()
        field.typeText("cost")
        let save = app.buttons["SaveVariable"]
        let ready = expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: save)
        wait(for: [ready], timeout: 10)
        let scope = app.switches["ShareVariable"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 6))
        XCTAssertTrue(scope.isHittable)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(scope.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        capture("41-save-value")
        save.tap()
        let confirmation = expectation(for: NSPredicate(format: "label CONTAINS 'cost'"), evaluatedWith: app.buttons["NameResult"])
        wait(for: [confirmation], timeout: 10)
        hit(app, "CloseSheet")
        hit(app, "OpenLibrary")
        chooseLibraryPage("Memory", in: app)
        let row = app.buttons["Variable.cost"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("cost") && row.label.contains("7"), row.label)
        XCTAssertTrue(row.isHittable)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertLessThan(row.frame.height, 80, "A short name should fit on one line at the default size")
        capture("45-recall")
        hit(app, "Variable.cost")
        let input = app.textFields["CalculatorInput"]
        let inserted = expectation(for: NSPredicate(format: "value == %@", "$cost"), evaluatedWith: input)
        wait(for: [inserted], timeout: 10)
        hit(app, "Key.×")
        hit(app, "Key.4")
        hit(app, "ExecuteButton")
        let result = app.buttons["LatestResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(result.label.contains("28"))
        capture("42-use-value")
    }

    @MainActor
    func testSampleDataIsAvailableFromMemory() {
        let app = launchCalculator()
        hit(app, "OpenLibrary")
        chooseLibraryPage("Memory", in: app)
        hit(app, "SampleTable")
        XCTAssertTrue(app.buttons["Table.measures"].waitForExistence(timeout: 6))
        capture("24-memory")
        hit(app, "Table.measures")
        hit(app, "ExecuteButton")
        hit(app, "TapeEntry")
        XCTAssertTrue(app.buttons["BookmarkResult"].waitForExistence(timeout: 6))
        capture("25-data")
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
