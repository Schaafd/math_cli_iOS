import XCTest

final class WorkspaceFlowTests: XCTestCase {
    @MainActor
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testWorkspace() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode"]
        app.launch()
        let input = app.textFields["CalculatorInput"]
        guard input.waitForExistence(timeout: 8) else {
            capture("00-launch")
            return XCTFail("No calculator input")
        }
        capture("01-open")
        input.tap()
        input.typeText("7 + 9 * 2")
        app.buttons["ExecuteButton"].tap()
        XCTAssertTrue(app.staticTexts["25"].waitForExistence(timeout: 5))
        capture("02-calculate")
        app.buttons["CommandDrawerButton"].tap()
        XCTAssertTrue(app.textFields["CommandDrawerSearch"].waitForExistence(timeout: 5))
        capture("03-commands")
        app.buttons["CommandDrawerDoneButton"].tap()

        for (index, name) in ["History", "Operations", "Settings"].enumerated() {
            let button = app.buttons[name].firstMatch
            if button.exists && button.isHittable {
                button.tap()
                capture("0\(4 + index)-\(name)")
            }
        }
    }
}
