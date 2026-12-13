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
    func calculatorButton(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        // Subscript matching also fetches values, labels and placeholders
        // for each candidate, including controls in the system keyboard.
        app.buttons.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    @MainActor
    func dismissKeyboardTip(in app: XCUIApplication) {
        // The first-use tip can sit outside the keyboard subtree. Its
        // Continue button has a system label, not a Math CLI identifier.
        // Absence is normal. Avoid a diagnostic tree dump on every keyboard
        // launch by waiting for the optional prompt with a separate waiter.
        let tip = app.buttons.matching(NSPredicate(format: "label == %@", "Continue")).firstMatch
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: tip
        )
        if XCTWaiter.wait(for: [visible], timeout: 5) == .completed { tip.tap() }
    }

    @MainActor
    func hit(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let control = calculatorButton(app, identifier)
        guard control.exists || control.waitForExistence(timeout: 10) else {
            capture("missing-" + identifier)
            return XCTFail("Missing \(identifier)", file: file, line: line)
        }
        if identifier == "ExecuteButton" && (!control.isEnabled || !control.isHittable) {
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
        hit(app, "CopyLatest")
        hit(app, "BookmarkLatest")
        XCTAssertTrue(app.buttons["BookmarkLatest"].label.contains("Remove"))
        hit(app, "BookmarkLatest")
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
    func testDuoPreferenceAndContrastKeepTheDraft() {
        let app = launchCalculator()
        hit(app, "Key.7")
        hit(app, "Settings")
        hit(app, "WorkspaceMode")
        let option = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Duo'")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.tap()
        hit(app, "Themes")
        hit(app, "Theme.high-contrast")
        hit(app, "CloseSheet")
        let prompt = app.textFields["CalculatorInput"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 7))
        XCTAssertEqual(prompt.value as? String, "7")
        let equals = app.buttons["ExecuteButton"]
        XCTAssertTrue(equals.isHittable)
        if app.windows.firstMatch.frame.width > 700 {
            XCTAssertGreaterThan(equals.frame.minX, prompt.frame.maxX)
        }
        capture("29-contrast")
        hit(app, "Key.×")
        hit(app, "Key.3")
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].label.contains("21"))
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
        hit(app, "ExplorePlot")
        let reading = app.descendants(matching: .any)["SampleReading"].firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 8))
        let former = reading.label
        hit(app, "NextPoint")
        XCTAssertNotEqual(reading.label, former)
        XCTAssertTrue(app.buttons["ExportSamples"].exists)
        capture("28-inspector")
        hit(app, "PreviousPoint")
        XCTAssertEqual(reading.label, former)
        hit(app, "ClosePlot")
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

final class ShareFlowTests: XCTestCase {
    @MainActor
    func testHistoryToPaperAndText() throws {
        let app = launchCalculator()
        for key in ["7", "+", "9", "×", "2"] { hit(app, "Key." + key) }
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].waitForExistence(timeout: 8))
        hit(app, "Key.×")
        hit(app, "Key.4")
        hit(app, "ExecuteButton")
        hit(app, "History")
        hit(app, "ShareHistory")
        XCTAssertTrue(app.buttons["SharePDF"].waitForExistence(timeout: 10))
        capture("41-napkin")
        hit(app, "PaperPreview")
        hit(app, "ZoomIn")
        hit(app, "ResetZoom")
        capture("45-proof")
        try app.performAccessibilityAudit(for: [.contrast]) { issue in
            print("Accessibility audit: \(issue.detailedDescription) — \(issue.element?.debugDescription ?? "No matching element")")
            return false
        }
        hit(app, "CloseProof")
        hit(app, "ChooseRows")
        hit(app, "SelectAllRows")
        XCTAssertFalse(app.buttons["UseRows"].isEnabled)
        hit(app, "SelectAllRows")
        hit(app, "UseRows")
        for name in ["Receipt", "Printer", "Blueprint"] {
            hit(app, "Paper." + name)
            XCTAssertTrue(app.buttons["SharePNG"].waitForExistence(timeout: 10))
            capture("42-" + name)
        }
        let text = app.segmentedControls.firstMatch.buttons["Text"]
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        text.tap()
        hit(app, "CopyFormatted")
        XCTAssertTrue(app.buttons["ShareText"].exists)
        capture("43-typeset")
        let latex = app.segmentedControls.buttons["LaTeX"].firstMatch
        XCTAssertTrue(latex.waitForExistence(timeout: 5))
        latex.tap()
        let output = app.descendants(matching: .any)["TextPreview"].firstMatch
        let visible = NSPredicate(format: "label CONTAINS %@", "\\times")
        wait(for: [expectation(for: visible, evaluatedWith: output)], timeout: 8)
        capture("46-latex")
    }

    @MainActor
    func testFormatADraftWithoutSubmittingIt() {
        let app = launchCalculator()
        hit(app, "Key.7")
        hit(app, "Key.+")
        hit(app, "History")
        hit(app, "ShareDraft")
        XCTAssertTrue(app.buttons["SharePNG"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.switches["IncludeAnswers"].exists)
        XCTAssertFalse(app.buttons["ChooseRows"].exists)
        capture("47-draft")
    }

    @MainActor
    func testSyncIsOptInAndFolderSelectionIsExplicit() {
        let app = launchCalculator()
        hit(app, "Notebooks")
        hit(app, "DriveSettings")
        XCTAssertTrue(app.descendants(matching: .any)["SyncSignIn"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["PickSyncFolder"].exists)
        XCTAssertFalse(app.buttons["SyncNow"].exists)
        capture("44-drive")
    }
}
