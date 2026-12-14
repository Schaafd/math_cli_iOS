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
    func promptForTyping(in app: XCUIApplication) -> XCUIElement {
        hit(app, "Keyboard")
        // First-use keyboard tips cover the system keyboard and can block
        // accessibility queries against the app underneath on a cold Duo.
        dismissKeyboardTip(in: app)
        let toggle = calculatorButton(app, "Keyboard")
        let typing = expectation(for: NSPredicate(format: "label == %@", "Show keypad"), evaluatedWith: toggle)
        wait(for: [typing], timeout: 30)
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
    func dismissKeyboardTip(in app: XCUIApplication) {
        // The first-use tip can sit outside the keyboard subtree. Its
        // Continue button has a system label, not a Math Zen identifier.
        // Absence is normal. Avoid a diagnostic tree dump on every keyboard
        // launch by waiting for the optional prompt with a separate waiter.
        let tip = app.buttons.matching(NSPredicate(format: "label == %@", "Continue")).firstMatch
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: tip
        )
        // One accessibility snapshot can outlast the optional wait. Resolve
        // the button once more if the system finished loading it meanwhile.
        if XCTWaiter.wait(for: [visible], timeout: 5) == .completed || (tip.exists && tip.isHittable) {
            tip.tap()
        }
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
    // Collect every issue in the sheet before returning to the normal
    // fail-fast setting. No audit findings are waived.
    @MainActor
    private func checkContrast(_ app: XCUIApplication) throws {
        let previous = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previous }
        try app.performAccessibilityAudit(for: [.contrast]) { issue in
            print("Accessibility audit: \(issue.detailedDescription) — \(issue.element?.debugDescription ?? "No matching element")")
            return false
        }
    }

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
        try checkContrast(app)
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
        let latex = app.segmentedControls.buttons["TeX"].firstMatch
        XCTAssertTrue(latex.waitForExistence(timeout: 5))
        latex.tap()
        let output = app.descendants(matching: .any)["TextPreview"].firstMatch
        let visible = NSPredicate(format: "label CONTAINS %@", "\\times")
        wait(for: [expectation(for: visible, evaluatedWith: output)], timeout: 8)
        capture("46-latex")

        app.segmentedControls.firstMatch.buttons["LaTeX"].tap()
        let image = calculatorButton(app, "LaTeXPreview")
        XCTAssertTrue(image.waitForExistence(timeout: 12))
        XCTAssertTrue(image.label.contains("25"))
        XCTAssertTrue(image.label.contains("100"))
        hit(app, "LaTeX.Midnight")
        XCTAssertTrue(calculatorButton(app, "ShareLaTeXPDF").waitForExistence(timeout: 12))
        capture("81-latex-notebook")
        hit(app, "CopyTeX")
        hit(app, "LaTeXSource")
        let source = app.descendants(matching: .any).matching(identifier: "LaTeXCode").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertTrue(source.label.contains("\\times"))
        XCTAssertTrue(source.label.contains("100"))
        XCTAssertTrue(calculatorButton(app, "ShareTeXFile").exists)
        capture("82-latex-source")
        hit(app, "CloseTeX")
        let include = app.switches["IncludeAnswers"].firstMatch
        XCTAssertTrue(include.waitForExistence(timeout: 8))
        include.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        wait(for: [expectation(for: NSPredicate(format: "exists == true AND NOT (label CONTAINS '100')"),
                               evaluatedWith: image)], timeout: 10)
        XCTAssertFalse(image.label.contains("25"))
        capture("83-latex-worksheet")
    }

    @MainActor
    func testFormatARealFractionFromTheCalculatorAndKeepEditing() {
        let app = launchCalculator()
        // Enter the same fraction and radical used in the tester notes.
        if !app.buttons["AngleUnit"].exists { hit(app, "ToggleScience") }
        for key in ["()", "1", "+"] { hit(app, "Key." + key) }
        if !calculatorButton(app, "Science.√").isHittable {
            // On particularly short displays the functions occupy a single
            // scrolling row. Reach the second half without changing layers.
            calculatorButton(app, "Science.tan").swipeLeft()
        }
        hit(app, "Science.√")
        for key in ["5", "()", "()", "÷", "2"] { hit(app, "Key." + key) }
        hit(app, "OpenLaTeX")
        XCTAssertTrue(calculatorButton(app, "LaTeXPreview").waitForExistence(timeout: 12))
        XCTAssertFalse(app.switches["IncludeAnswers"].exists)
        let imageButton = calculatorButton(app, "ShareLaTeXPNG")
        wait(for: [expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: imageButton)],
             timeout: 10)
        capture("84-latex-fraction")
        hit(app, "LaTeX.Clear")
        hit(app, "LaTeXPreview")
        hit(app, "ZoomIn")
        let fit = calculatorButton(app, "ResetZoom")
        XCTAssertTrue((fit.value as? String)?.contains("150") == true)
        hit(app, "ResetZoom")
        XCTAssertTrue((fit.value as? String)?.contains("100") == true)
        capture("85-latex-clear")
        hit(app, "CloseProof")
        hit(app, "LaTeXSource")
        let source = app.descendants(matching: .any).matching(identifier: "LaTeXCode").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertEqual(source.label, #"\frac{1 + \sqrt{5}}{2}"#)
        hit(app, "CloseTeX")
        hit(app, "CloseSheet")
        XCTAssertEqual(app.textFields["CalculatorInput"].value as? String, "(1+sqrt(5))÷2")
        hit(app, "ExecuteButton")
        XCTAssertTrue(calculatorButton(app, "LatestResult").waitForExistence(timeout: 8))
        hit(app, "OpenLaTeX")
        let image = calculatorButton(app, "LaTeXPreview")
        XCTAssertTrue(image.waitForExistence(timeout: 12))
        XCTAssertTrue(image.label.contains("1.618033"))
        capture("86-latex-result")
    }

    @MainActor
    func testDisplayTeXFromTheKeyboardPreservesTheOriginalDraft() throws {
        let app = launchCalculator(["-UITestDark"])
        let input = promptForTyping(in: app)
        let integral = #"\int_0^\pi \sin(x)\,dx=2"#
        input.typeText(integral)
        wait(for: [expectation(for: NSPredicate(format: "value == %@", integral),
                               evaluatedWith: input)], timeout: 10)
        hit(app, "OpenLaTeX")
        let preview = calculatorButton(app, "LaTeXPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertEqual(preview.label, integral)
        hit(app, "LaTeX.Midnight")
        XCTAssertTrue(calculatorButton(app, "ShareLaTeXPDF").waitForExistence(timeout: 12))
        capture("88-latex-integral")
        try checkContrast(app)
        let selected = calculatorButton(app, "LaTeX.Midnight")
        XCTAssertTrue(selected.isSelected)
        XCTAssertEqual(selected.label, "Midnight paper")
        let clear = calculatorButton(app, "LaTeX.Clear")
        XCTAssertFalse(clear.isSelected)
        XCTAssertEqual(clear.label, "Clear, transparent background")
        hit(app, "LaTeXSource")
        let source = app.descendants(matching: .any).matching(identifier: "LaTeXCode").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertEqual(source.label, integral)
        hit(app, "CloseTeX")
        hit(app, "CloseSheet")
        XCTAssertEqual(input.value as? String, integral)
        XCTAssertFalse(calculatorButton(app, "LatestResult").exists)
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
