import XCTest

extension XCTestCase {
    @MainActor
    func capture(_ name: String) {
        // Capture the settled sheet, orientation or keyboard, including
        // system animations that XCTest does not track as app activity.
        RunLoop.current.run(until: Date().addingTimeInterval(0.85))
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func launchCalculator(_ options: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode"] + options
        app.launch()
        XCTAssertTrue(app.textFields["CalculatorInput"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    func hit(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let control = app.descendants(matching: .any)[identifier].firstMatch
        guard control.waitForExistence(timeout: 7) else {
            capture("missing-" + identifier)
            return XCTFail("Missing \(identifier)", file: file, line: line)
        }
        if identifier == "ExecuteButton" {
            let ready = NSPredicate(format: "isEnabled == true AND isHittable == true")
            let enabled = expectation(for: ready, evaluatedWith: control)
            wait(for: [enabled], timeout: 10)
        }
        control.tap()
    }
}

final class WorkspaceFlowTests: XCTestCase {
    @MainActor
    func testWorkspace() {
        let app = launchCalculator()
        capture("01-open")
        for key in ["7", "+", "9", "×", "2"] { hit(app, "Key." + key) }
        hit(app, "ExecuteButton")
        let answer = app.buttons["LatestResult"].firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertTrue(answer.label.contains("25"))
        capture("02-calculate")
        for key in ["×", "4"] { hit(app, "Key." + key) }
        hit(app, "ExecuteButton")
        XCTAssertTrue(answer.label.contains("100"))
        capture("03-tape")
        hit(app, "OpenLibrary")
        XCTAssertTrue(app.textFields["SearchCommands"].waitForExistence(timeout: 6))
        capture("04-library")
        hit(app, "CloseSheet")
        hit(app, "History")
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 6))
        capture("05-history")
        hit(app, "CloseSheet")
        hit(app, "Settings")
        capture("06-settings")
        hit(app, "Themes")
        capture("07-themes")
        hit(app, "Theme.iris")
        XCTAssertTrue(app.staticTexts["PlanHeading"].waitForExistence(timeout: 8))
        capture("08-plans")
    }

    @MainActor
    func testGraphAndLandscape() {
        let app = launchCalculator(["-UITestDark"])
        defer { XCUIDevice.shared.orientation = .portrait }
        hit(app, "PlotExample")
        XCTAssertTrue(app.buttons["InspectPlot"].waitForExistence(timeout: 8))
        capture("09-plot")
        hit(app, "InspectPlot")
        XCTAssertTrue(app.buttons["BookmarkResult"].waitForExistence(timeout: 6))
        capture("10-inspect")
        hit(app, "BookmarkResult")
        hit(app, "CloseSheet")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["ExecuteButton"].waitForExistence(timeout: 6))
        capture("11-landscape")
        hit(app, "Key.8")
        hit(app, "Key.÷")
        hit(app, "Key.0")
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["CalculationError"].waitForExistence(timeout: 5))
        capture("12-error")
        hit(app, "Key.delete")
        hit(app, "Key.4")
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].label.contains("2"))
    }
}
