import XCTest

final class MathCLIUITestsLaunchTests: XCTestCase {
    @MainActor
    func testLaunchShowsCalculatorAtLargeType() {
        let app = launchCalculator(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityExtraExtraLarge"])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertTrue(app.buttons["OpenLibrary"].isHittable)
        XCTAssertTrue(app.buttons["ExecuteButton"].isHittable)
        XCTAssertTrue(app.buttons["Key.9"].isHittable)
        capture("13-large-text")
    }
}
