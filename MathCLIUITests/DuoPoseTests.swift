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
                               returningTo cover: CGSize? = nil, controls: [XCUIElement] = [],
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
        // The calculator and the graph have separate hit regions. After a
        // hinge change the keypad can become active before the canvas.
        let targets = [execute] + controls
        let ready = targets.map { item in
            expectation(for: NSPredicate(format: "exists == true AND isHittable == true"), evaluatedWith: item)
        }
        wait(for: ready, timeout: 20)
        for item in targets { XCTAssertTrue(item.isHittable, file: file, line: line) }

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
    func testDockUndockAndUnfoldAnOpenGraph() throws {
        try startOnCover()
        let app = launchCalculator()
        let window = app.windows.firstMatch
        let field = app.textFields["CalculatorInput"]
        let trace = calculatorButton(app, "GraphTrace")
        let equals = calculatorButton(app, "ExecuteButton")
        let close = calculatorButton(app, "CloseGraph")
        hit(app, "Key.7")
        hit(app, "GraphButton")
        XCTAssertTrue(trace.waitForExistence(timeout: 10))
        hit(app, "GraphZoomIn")
        hit(app, "GraphTrace")
        let inspection = app.descendants(matching: .any).matching(identifier: "TraceReadout").firstMatch
        XCTAssertTrue(inspection.waitForExistence(timeout: 8))
        XCTAssertFalse(equals.exists && equals.isHittable)
        captureWindow(window, name: "70-cover-graph", wide: false)
        try pose(180)
        func verifyDock(_ name: String, _ draft: String) {
            verifyDisplay(app, wide: true, draft: draft, name: name, controls: [trace, close])
            XCTAssertLessThan(close.frame.maxX, field.frame.minX)
            XCTAssertGreaterThan(equals.frame.minX, window.frame.midX)
            XCTAssertGreaterThan(field.frame.minX, window.frame.midX)
        }
        verifyDock("71-open-with-graph", "7")
        XCTAssertTrue(inspection.exists)
        hit(app, "Key.+")
        hit(app, "Key.9")
        hit(app, "GraphTrace")
        hit(app, "ExpandGraph")
        XCTAssertTrue(calculatorButton(app, "DockGraph").waitForExistence(timeout: 10))
        XCTAssertFalse(equals.exists && equals.isHittable)
        captureWindow(window, name: "72-expanded-graph")
        hit(app, "DockGraph")
        verifyDock("73-dock-graph", "7+9")
        hit(app, "CloseGraph")
        verifyDisplay(app, wide: true, draft: "7+9", name: "74-wide-calculator")
        XCTAssertFalse(trace.exists)
        XCTAssertLessThan(calculatorButton(app, "Science.sin").frame.maxX, window.frame.midX)
        hit(app, "GraphButton")
        verifyDock("75-graph-from-keypad", "7+9")
        XCTAssertTrue(calculatorButton(app, "CurveExamples").isHittable)
        try pose(125)
        verifyDock("76-book-with-graph", "7+9")
        hit(app, "ExecuteButton")
        XCTAssertTrue(calculatorButton(app, "LatestResult").waitForExistence(timeout: 8))
        XCTAssertTrue(calculatorButton(app, "LatestResult").label.contains("16"))
        try pose(0)
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertFalse(equals.exists && equals.isHittable)
        hit(app, "CloseGraph")
        XCTAssertTrue(calculatorButton(app, "LatestResult").waitForExistence(timeout: 10))
        XCTAssertTrue(calculatorButton(app, "LatestResult").label.contains("16"))
    }

    // The other two tests use normal timing. Slow down this one so a
    // software-rendered simulator can capture intermediate positions.
    @MainActor
    func testGraphResizingKeepsTheChosenLayerAndAngle() throws {
        try startOnCover()
        let app = launchCalculator(["-UITestInspectDock"])
        let cube = calculatorButton(app, "Science.x³")
        let angle = calculatorButton(app, "AngleUnit")
        let trace = calculatorButton(app, "GraphTrace")
        hit(app, "Key.3")
        try pose(180)
        print("Duo recording begin")
        fflush(stdout)
        verifyDisplay(app, wide: true, draft: "3", name: "77-wide-before-choice")
        hit(app, "AngleUnit")
        hit(app, "LayerPicker")
        let powers = app.buttons["Powers and roots"].firstMatch
        XCTAssertTrue(powers.waitForExistence(timeout: 8))
        powers.tap()
        XCTAssertTrue(cube.waitForExistence(timeout: 8))
        XCTAssertEqual(angle.value as? String, "Degrees")
        hit(app, "GraphButton")
        verifyDisplay(app, wide: true, draft: "3", name: "78-docked-powers", controls: [cube, trace])
        XCTAssertLessThan(trace.frame.maxX, cube.frame.minX)
        XCTAssertEqual(angle.value as? String, "Degrees")
        hit(app, "CloseGraph")
        verifyDisplay(app, wide: true, draft: "3", name: "79-wide-powers", controls: [cube])
        print("Duo recording end")
        fflush(stdout)
        XCTAssertFalse(trace.exists)
        XCTAssertEqual(angle.value as? String, "Degrees")
        hit(app, "Science.x³")
        hit(app, "ExecuteButton")
        let result = calculatorButton(app, "LatestResult")
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Result 27")
    }

    @MainActor
    private func startOnCover() throws {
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
    }

    @MainActor
    func testFoldCarriesDraftBetweenDisplays() throws {
        try startOnCover()
        let app = launchCalculator()
        hit(app, "Key.7")
        verifyDisplay(app, wide: false, draft: "7", name: "31-closed")
        let cover = app.windows.firstMatch.frame.size
        try pose(180)
        verifyDisplay(app, wide: true, draft: "7", name: "32-unfolded")
        let openFrame = app.windows.firstMatch.frame
        let functions = calculatorButton(app, "Science.sin")
        let equals = calculatorButton(app, "ExecuteButton")
        XCTAssertTrue(functions.waitForExistence(timeout: 8))
        XCTAssertLessThan(functions.frame.midX, openFrame.minX + openFrame.width * 0.25)
        XCTAssertGreaterThan(equals.frame.midX, openFrame.minX + openFrame.width * 0.75)
        XCTAssertLessThan(app.textFields["CalculatorInput"].frame.maxY, functions.frame.minY)
        XCTAssertFalse(calculatorButton(app, "GraphTrace").exists)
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
        dismissKeyboardTip(in: app)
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
