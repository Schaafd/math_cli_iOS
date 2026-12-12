import XCTest

final class MathCLIUITestsLaunchTests: XCTestCase {
    @MainActor
    private func audit(_ app: XCUIApplication) throws {
        // Keep issue details in the text log as well as in the result bundle.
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
