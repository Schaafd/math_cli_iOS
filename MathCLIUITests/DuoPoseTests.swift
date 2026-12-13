import XCTest
import UIKit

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
                               returningTo cover: CGSize? = nil,
                               file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        let field = app.textFields["CalculatorInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), file: file, line: line)
        // The text field remains visible during the transition. XCTest can
        // briefly report the old size class and a scaled-down window. Wait for
        // two matching readings on the target panel. On refold we also require
        // the original cover dimensions, allowing for subpoint rounding.
        func sameSize(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
            abs(lhs.width - rhs.width) < 0.5 && abs(lhs.height - rhs.height) < 0.5
        }
        let deadline = Date().addingTimeInterval(30)
        var previous: CGSize?
        var settled = false
        repeat {
            let size = window.frame.size
            let onPanel = window.horizontalSizeClass == (wide ? .regular : .compact)
            let restored = cover.map { sameSize($0, size) } ?? true
            if onPanel && restored && min(size.width, size.height) >= 320 {
                if let previous, sameSize(previous, size) {
                    settled = true
                    break
                }
                previous = size
            } else {
                previous = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        } while Date() < deadline
        XCTAssertTrue(settled, "Display did not settle at \(name) \(window.frame)", file: file, line: line)
        XCTAssertEqual(window.horizontalSizeClass == .regular, wide,
                       "Unexpected display at \(name) \(window.frame)", file: file, line: line)
        XCTAssertEqual(field.value as? String, draft, file: file, line: line)
        // UIKit can update the size class before the new display accepts
        // touches. Require a live hit target before capturing that display.
        let execute = app.buttons["ExecuteButton"]
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: execute)
        wait(for: [ready], timeout: 10)
        XCTAssertTrue(execute.isHittable, file: file, line: line)

        captureWindow(window, name: name, wide: wide, file: file, line: line)
    }

    @MainActor
    private func captureWindow(_ window: XCUIElement, name: String, wide: Bool = true,
                               file: StaticString = #filePath, line: UInt = #line) {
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
        // XCTest stops immediately on a failed UI assertion. A teardown
        // block also restores the outside display on that path.
        addTeardownBlock {
            try await MainActor.run {
                try SimulatorHinge.setOrientation(.portrait)
                try SimulatorHinge.setAngle(0)
            }
            try await Task.sleep(for: .seconds(2))
        }
        try SimulatorHinge.setOrientation(.portrait)
        try pose(0)
        let app = launchCalculator()
        hit(app, "Key.7")
        verifyDisplay(app, wide: false, draft: "7", name: "31-closed")
        let cover = app.windows.firstMatch.frame.size
        try pose(180)
        verifyDisplay(app, wide: true, draft: "7", name: "32-unfolded")
        hit(app, "Key.+")
        hit(app, "Key.9")
        try pose(125)
        verifyDisplay(app, wide: true, draft: "7+9", name: "33-partial")
        let window = app.windows.firstMatch
        let field = app.textFields["CalculatorInput"]
        let seven = app.buttons["Key.7"]
        let book = window.frame
        print("Duo book: \(book) field \(field.frame) keys \(seven.frame)")
        XCTAssertGreaterThan(book.width, book.height)
        XCTAssertLessThan(field.frame.maxX, book.midX)
        XCTAssertGreaterThan(seven.frame.minX, book.midX)

        // XCUIDevice can report a successful rotation while the Duo's
        // inner display stays put. Use Device Hub's orientation control.
        // The inner panel's long axis is perpendicular to the cover's.
        try SimulatorHinge.setOrientation(.landscapeLeft)
        let deadline = Date().addingTimeInterval(12)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let size = window.frame.size
            print("Duo rotation: \(size)")
            if size.height > size.width { break }
        } while Date() < deadline
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        verifyDisplay(app, wide: true, draft: "7+9", name: "34-rotated")
        let tabletop = window.frame
        print("Duo tabletop: \(tabletop) field \(field.frame) keys \(seven.frame)")
        XCTAssertGreaterThan(tabletop.height, tabletop.width)
        XCTAssertLessThan(field.frame.maxY, tabletop.midY)
        XCTAssertGreaterThan(seven.frame.minY, tabletop.midY)

        hit(app, "Keyboard")
        let tip = app.buttons["Continue"].firstMatch
        if tip.waitForExistence(timeout: 2), tip.isHittable { tip.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        captureWindow(window, name: "40-duo-typing")
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThan(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
        XCTAssertEqual(field.value as? String, "7+9")
        hit(app, "Keyboard")
        XCTAssertTrue(seven.waitForExistence(timeout: 10))
        hit(app, "Key.×")
        hit(app, "Key.2")
        try SimulatorHinge.setOrientation(.portrait)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        try pose(0)
        verifyDisplay(app, wide: false, draft: "7+9×2", name: "35-refolded", returningTo: cover)
        hit(app, "ExecuteButton")
        let answer = app.buttons["LatestResult"]
        XCTAssertTrue(answer.waitForExistence(timeout: 7))
        XCTAssertTrue(answer.label.contains("25"))
        capture("36-done")
    }
}
#endif
