import XCTest

#if targetEnvironment(simulator)
/// Exercise a single live calculator across display changes. Only the Duo CI
/// destination runs this test. The hinge helper is part of the test runner.
final class DuoPoseTests: XCTestCase {
    @MainActor
    private func pose(_ degrees: Double) throws {
        try SimulatorHinge.setAngle(degrees)
        // The display change is a system transition outside XCTest's idle tracking.
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
    }

    @MainActor
    private func verifyDisplay(_ app: XCUIApplication, wide: Bool, draft: String, name: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        let field = app.textFields["CalculatorInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), file: file, line: line)
        // Check the active window as well as the text. Sending a simulated
        // angle alone is not evidence that the OS changed displays.
        XCTAssertEqual(window.horizontalSizeClass == .regular, wide,
                       "Unexpected display at \(name) \(window.frame)", file: file, line: line)
        XCTAssertEqual(field.value as? String, draft, file: file, line: line)
        XCTAssertTrue(app.buttons["ExecuteButton"].isHittable, file: file, line: line)

        // XCUIScreen.main stays on the exterior when the inner panel is lit.
        // Capture the resolved window so the image follows the calculator.
        let shot = window.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if wide, let pixels = shot.image.cgImage {
            XCTAssertGreaterThan(min(pixels.width, pixels.height), 1_800,
                                 "Captured the outer display at \(name)", file: file, line: line)
        }
    }

    @MainActor
    func testFoldCarriesDraftBetweenDisplays() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Duo") == true ||
                ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
            throw XCTSkip("Requires the iPhone Duo simulator")
        }
        defer {
            XCUIDevice.shared.orientation = .portrait
            try? pose(0)
        }
        try pose(0)
        let app = launchCalculator()
        hit(app, "Key.7")
        verifyDisplay(app, wide: false, draft: "7", name: "31-closed")
        try pose(180)
        verifyDisplay(app, wide: true, draft: "7", name: "32-unfolded")
        hit(app, "Key.+")
        hit(app, "Key.9")
        try pose(125)
        verifyDisplay(app, wide: true, draft: "7+9", name: "33-partial")
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        verifyDisplay(app, wide: true, draft: "7+9", name: "34-rotated")
        hit(app, "Key.×")
        hit(app, "Key.2")
        XCUIDevice.shared.orientation = .portrait
        try pose(0)
        verifyDisplay(app, wide: false, draft: "7+9×2", name: "35-refolded")
        hit(app, "ExecuteButton")
        let answer = app.buttons["LatestResult"]
        XCTAssertTrue(answer.waitForExistence(timeout: 7))
        XCTAssertTrue(answer.label.contains("25"))
        capture("36-done")
    }
}
#endif
