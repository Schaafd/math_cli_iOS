import XCTest

final class InstrumentTests: XCTestCase {
    @MainActor
    func testPublicSearchOpensAReferenceWithoutRunningIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestDiscovery", "command.mean"]
        app.launch()
        XCTAssertTrue(app.navigationBars["mean"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["InsertCommand"].exists)
        XCTAssertTrue(app.buttons["UseExample"].exists)
        XCTAssertFalse(app.textFields["SearchCommands"].exists)
        capture("61-spotlight-mean")
        hit(app, "UseExample")
        XCTAssertTrue(app.textFields["CalculatorInput"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["CalculatorInput"].value as? String, "mean 2 4 4 6 9")
        XCTAssertFalse(app.buttons["LatestResult"].exists)
    }

    @MainActor
    func testGraphSearchAndSystemActionsSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestDiscovery", "graph"]
        app.launch()
        XCTAssertTrue(app.buttons["AddCurve"].waitForExistence(timeout: 15))
        hit(app, "CloseGraph")
        hit(app, "Settings")
        XCTAssertTrue(app.buttons["Themes"].waitForExistence(timeout: 8))
        // Subscript lookup also reads labels, values and placeholders for
        // every control in Settings. Match only the ID and reuse the row
        // we scrolled into view instead of searching the whole form again.
        let link = app.buttons.matching(NSPredicate(format: "identifier == %@", "SystemActions")).firstMatch
        let form = app.collectionViews.firstMatch
        for attempt in 0...3 {
            if link.exists && link.isHittable { break }
            guard attempt < 3 else {
                capture("missing-SystemActions")
                return XCTFail("Siri, Shortcuts and Spotlight was not reachable in Settings.")
            }
            if form.exists { form.swipeUp() }
            else if app.tables.firstMatch.exists { app.tables.firstMatch.swipeUp() }
            else { app.swipeUp() }
        }
        link.tap()
        XCTAssertTrue(app.navigationBars["System actions"].waitForExistence(timeout: 8))
        let answer = app.staticTexts["SiriExampleAnswer"].firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        XCTAssertEqual(answer.label, "Result 120")
        hit(app, "NextSiriExample")
        XCTAssertEqual(answer.label, "Result 0.5")
        capture("62-system-actions")
    }

    @MainActor
    func testScientificLayersKeepTheExpressionAndAngleUnits() {
        let app = launchCalculator()
        if !app.buttons["AngleUnit"].exists { hit(app, "ToggleScience") }
        hit(app, "AngleUnit")
        hit(app, "Science.sin")
        for key in ["3", "0"] { hit(app, "Key." + key) }
        capture("52-science-degrees")
        hit(app, "ExecuteButton")
        let result = app.buttons["LatestResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "Result 0.5")
        hit(app, "NextLayer")
        hit(app, "Science.asin")
        hit(app, "ExecuteButton")
        XCTAssertEqual(result.label, "Result 30")
        hit(app, "NextLayer")
        capture("53-science-powers")
        hit(app, "Science.x³")
        hit(app, "ExecuteButton")
        XCTAssertTrue(result.label.replacingOccurrences(of: ",", with: "").contains("27000"))
    }

    @MainActor
    func testGraphTraceTableAndReturnToDraft() {
        let app = launchCalculator()
        hit(app, "Key.8")
        hit(app, "GraphButton")
        XCTAssertTrue(app.buttons["AddCurve"].waitForExistence(timeout: 8))
        capture("54-graph")
        hit(app, "GraphZoomIn")
        hit(app, "GraphTrace")
        capture("55-trace")
        hit(app, "GraphTable")
        XCTAssertTrue(app.buttons["GraphTableDone"].waitForExistence(timeout: 8))
        capture("56-table")
        hit(app, "GraphTableDone")
        hit(app, "CloseGraph")
        XCTAssertEqual(app.textFields["CalculatorInput"].value as? String, "8")
    }

    @MainActor
    func testAddCurveAndRestoreItsWindow() {
        let app = launchCalculator(["-UITestDark"])
        hit(app, "GraphButton")
        hit(app, "AddCurve")
        let input = app.textFields["CurveExpression"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("x^2-1")
        capture("57-edit-curve")
        hit(app, "SaveCurve")
        XCTAssertTrue(app.buttons["Curve.2"].waitForExistence(timeout: 8))
        hit(app, "GraphAnalysis")
        XCTAssertTrue(app.buttons["GraphAnalysisDone"].waitForExistence(timeout: 8))
        capture("58-graph-analysis")
        hit(app, "GraphAnalysisDone")
        hit(app, "CloseGraph")
        hit(app, "GraphButton")
        XCTAssertTrue(app.buttons["Curve.2"].waitForExistence(timeout: 8))
        capture("59-two-curves")
    }
}
