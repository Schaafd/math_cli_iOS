import XCTest

final class MathCLIUITestsLaunchTests: XCTestCase {
    @MainActor
    private func audit(_ app: XCUIApplication) throws {
        // Finish every audit, including after an issue. All reported issues
        // still fail the test. Print enough detail to fix them together.
        let previous = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previous }
        for name in ["History", "Settings", "Keyboard", "ExecuteButton", "OpenLibrary"] {
            let button = app.buttons[name].firstMatch
            let frame = button.frame
            XCTAssertGreaterThanOrEqual(frame.width, 44, name)
            XCTAssertGreaterThanOrEqual(frame.height, 44, name)
            XCTAssertTrue(button.isHittable, name)
        }
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .contrast]) { issue in
            print("Accessibility audit: \(issue.detailedDescription) — \(issue.element?.debugDescription ?? "No matching element")")
            return false
        }
    }

    @MainActor
    func testReadoutAndKeypadAccessibility() throws {
        let app = launchCalculator()
        for key in ["4", "×", "3"] { hit(app, "Key." + key) }
        hit(app, "ExecuteButton")
        XCTAssertTrue(app.buttons["LatestResult"].waitForExistence(timeout: 7))
        try audit(app)
    }

    @MainActor
    func testLaunchShowsCalculatorAtLargeType() throws {
        let app = launchCalculator(["-UITestLarge"])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertTrue(app.buttons["OpenLibrary"].isHittable)
        XCTAssertTrue(app.buttons["ExecuteButton"].isHittable)
        XCTAssertTrue(app.buttons["Key.9"].isHittable)
        capture("13-large-text")
        try audit(app)
    }
}
