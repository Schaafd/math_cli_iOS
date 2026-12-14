import XCTest
import SwiftUI
import SwiftData
@testable import MathCLI

@MainActor
final class DisplayTests: XCTestCase {
    // Like StorageRoot, own the SwiftData container for the entire session.
    private var retainedContainer: ModelContainer?

    func testAllReadoutColorsStayLegibleAgainstEveryScreen() {
        // Check the actual resolved sRGB inks, including legacy preferences.
        func luminance(_ color: Color) -> Double {
            let c = color.resolve(in: EnvironmentValues())
            func channel(_ raw: Float) -> Double {
                let n = Double(raw)
                return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue)
        }
        for theme in MathCLITheme.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let palette = theme.palette(scheme)
                for choice in MathCLITextColor.allCases {
                    let foreground = luminance(palette.readout(choice.rawValue))
                    for background in [palette.top, palette.base] {
                        let ratio = (foreground + 0.05) / (luminance(background) + 0.05)
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme) · \(choice)")
                    }
                    if palette.contrast { XCTAssertEqual(foreground, 1, accuracy: 0.0001) }
                }
            }
        }
    }

    func testKeyAndControlContrastInEveryPalette() {
        func luminance(_ color: Color, over base: Color, white: Double = 0) -> Double {
            let v = color.resolve(in: EnvironmentValues()), b = base.resolve(in: EnvironmentValues())
            func channel(_ component: Float, _ background: Float) -> Double {
                let source = component * v.opacity + background * (1 - v.opacity)
                let n = Double(source) * (1 - white) + white
                return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(v.red, b.red) + 0.7152 * channel(v.green, b.green) +
                   0.0722 * channel(v.blue, b.blue)
        }
        for theme in MathCLITheme.allCases {
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let p = theme.palette(scheme)
                func check(_ role: String, _ ink: Color, _ face: Color, wash: Double = 0, minimum: Double = 4.5) {
                    let a = luminance(ink, over: p.deck), b = luminance(face, over: p.deck, white: wash)
                    let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, minimum, "\(theme) \(scheme) \(role)")
                }
                // Check both ends of each key's subtle highlight gradient.
                for wash in [0.0, p.night ? 0.04 : 0.16] {
                    check("digit", p.digit, p.key, wash: wash)
                    check("operator", p.tint, p.symbolKey, wash: wash)
                    check("utility", p.quiet, p.utilityKey, wash: wash)
                    check("function", p.tint, p.utilityKey, wash: wash)
                    check("equals", Color(rgb: 0x192023), p.highlight, wash: wash)
                }
                // The footer floats on a material. Its own colors must work
                // without borrowing contrast from whatever is behind it.
                check("export", p.onTint, p.tint, minimum: 7)
                check("sheet confirmation", p.deck, p.digit, minimum: 7)
                check("PDF and copy", p.digit, p.utilityKey, minimum: 7)
                check("source", p.digit, p.key, minimum: 7)
                check("quick", p.quiet, p.deck)
                check("sheet detail", p.quiet, Color(rgb: p.night ? 0x2C2C2E : 0xFFFFFF))
                check("sheet footer", p.quiet, Color(rgb: p.night ? 0x1C1C1E : 0xF2F2F7))
                check("title", p.glow, p.top)
                check("plot label", Color.white, p.base)
                check("library", p.tint, p.deck)
                check("error", p.error, p.top)
            }
        }
    }

    func testSizeClassesAndReservedRegions() {
        let size = CGSize(width: 844, height: 652)
        let center = CGRect(x: 410, y: 0, width: 24, height: size.height)
        let horizontal = CGRect(x: 0, y: 316, width: size.width, height: 20)
        for keyboard in [true, false] {
            for region in [horizontal, center] {
                let geometry = WorkspaceGeometry.resolve(size: size, regular: true, mode: .automatic,
                                                         typing: keyboard, divisions: [region])
                XCTAssertFalse(geometry.display.intersects(region))
                XCTAssertFalse(geometry.controls.intersects(region))
                XCTAssertFalse(geometry.display.intersects(geometry.controls))
                XCTAssertEqual(geometry.layout, region == center ? .book : .tabletop)
            }
        }
        for w in [0, 250, 320, 375, 465, 590, 690, 834, 1024, 1366] {
            for h in [0, 70, 200, 320, 445, 592, 800, 1000] {
                let size = CGSize(width: CGFloat(w), height: CGFloat(h))
                let g = WorkspaceGeometry.resolve(size: size, regular: w >= 640, mode: .automatic, typing: false, divisions: [])
                for frame in [g.display, g.controls] {
                    XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    XCTAssertGreaterThanOrEqual(frame.minY, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width)
                    XCTAssertLessThanOrEqual(frame.maxY, size.height)
                }
            }
        }
    }

    func testOnlyAFinishedDockClicksIncludingWhenTheInnerDisplayBecomesActive() {
        let start = ContinuousClock.now
        var click = DockFeedback()
        XCTAssertFalse(click.scene(.active, at: start))
        let first = click.begin()
        _ = click.begin() // Before the animation lands, close the graph.
        XCTAssertFalse(click.landed(first, at: start))
        let second = click.begin()
        XCTAssertTrue(click.landed(second, at: start))
        XCTAssertFalse(click.landed(second, at: start))
        XCTAssertFalse(click.scene(.inactive, at: start))
        let unfolded = click.begin()
        XCTAssertFalse(click.landed(unfolded, at: start))
        XCTAssertTrue(click.scene(.active, at: start + .milliseconds(100)))
        XCTAssertFalse(click.scene(.active, at: start + .milliseconds(200)))
        let background = click.begin()
        XCTAssertFalse(click.scene(.background, at: start))
        XCTAssertFalse(click.landed(background, at: start))
        XCTAssertFalse(click.scene(.active, at: start + .milliseconds(100)))
        let ended = click.begin()
        XCTAssertFalse(click.scene(.inactive, at: start))
        XCTAssertFalse(click.landed(ended, at: start))
        XCTAssertFalse(click.scene(.active, at: start + .seconds(5)))
    }

    func testOpeningWideStartsWithOneCalculatorAndOffersARealGraphPane() throws {
        for size in [CGSize(width: 862, height: 636), CGSize(width: 668, height: 836)] {
            let initial = WorkspaceGeometry.resolve(size: size, regular: true, mode: .automatic,
                                                     typing: false, divisions: [])
            XCTAssertEqual(initial.layout, .stacked)
            XCTAssertEqual(initial.display.width, size.width)
            XCTAssertEqual(initial.controls.width, size.width)
            XCTAssertGreaterThanOrEqual(initial.controls.height, 335)
            let pair = try XCTUnwrap(WorkspaceGeometry.dock(size: size, regular: true, divisions: []))
            XCTAssertLessThan(pair.display.midX, pair.controls.minX)
            XCTAssertGreaterThanOrEqual(pair.display.width, 300)
            XCTAssertGreaterThanOrEqual(pair.controls.width, 300)
            XCTAssertFalse(pair.display.intersects(pair.controls))
            let keypad = WorkspaceGeometry.dockedCalculator(size: pair.controls.size, typing: false)
            XCTAssertGreaterThanOrEqual(keypad.controls.height, 398)
            XCTAssertEqual(keypad.controls.width, pair.controls.width)
            XCTAssertGreaterThanOrEqual(keypad.display.height, 168)
        }
        for size in [CGSize(width: 390, height: 732), CGSize(width: 793, height: 320)] {
            XCTAssertNil(WorkspaceGeometry.dock(size: size, regular: false, divisions: []))
        }
        let book = CGSize(width: 880, height: 626)
        let seam = CGRect(x: 443, y: 0, width: 36, height: book.height)
        let split = try XCTUnwrap(WorkspaceGeometry.dock(size: book, regular: true, divisions: [seam]))
        XCTAssertLessThan(split.display.maxX, seam.minX)
        XCTAssertGreaterThan(split.controls.minX, seam.maxX)
        let nearEdge = CGRect(x: 41, y: 0, width: 30, height: book.height)
        XCTAssertNil(WorkspaceGeometry.dock(size: book, regular: true, divisions: [nearEdge]))
    }

    func testFoldNearTheEdgeDoesNotCoverInputOrKeys() {
        for mode in WorkspaceMode.allCases {
            for typing in [true, false] {
                let size = CGSize(width: 680, height: 410)
                for edge in [0, 30, 100, 206, 258, 385, 399, 482, 661] {
                    let vertical = CGRect(x: CGFloat(edge), y: -30, width: 14, height: 510)
                    let horizontal = CGRect(x: -30, y: CGFloat(edge), width: 800, height: 14)
                    for fold in [vertical, horizontal] {
                        let result = WorkspaceGeometry.resolve(size: size, regular: false, mode: mode,
                                                               typing: typing, divisions: [fold])
                        for rect in [result.display, result.controls] where !rect.isEmpty {
                            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(rect))
                            XCTAssertFalse(rect.intersects(fold))
                        }
                    }
                }
            }
        }
        let size = CGSize(width: 630, height: 820)
        let duo = WorkspaceGeometry.resolve(size: size, regular: false, mode: .duo, typing: true, divisions: [])
        XCTAssertEqual(duo.layout, .sideBySide)
        let stacked = WorkspaceGeometry.resolve(size: size, regular: true, mode: .stacked, typing: false, divisions: [])
        XCTAssertEqual(stacked.layout, .stacked)
        let tinyPhone = WorkspaceGeometry.resolve(size: CGSize(width: 320, height: 510), regular: false,
                                                  mode: .automatic, typing: false, divisions: [], preferredHeight: 550)
        XCTAssertGreaterThanOrEqual(tinyPhone.display.height, 208)
    }

    func testPortraitUsesFullScientificKeypadUnlessDuoOrTyping() {
        let portrait = CGSize(width: 834, height: 1150)
        let shape = WorkspaceGeometry.resolve(size: portrait, regular: true, mode: .automatic,
                                               typing: false, divisions: [])
        XCTAssertEqual(shape.layout, .stacked)
        XCTAssertEqual(shape.controls.width, portrait.width)
        for mode in WorkspaceMode.allCases {
            let result = WorkspaceGeometry.resolve(size: portrait, regular: true, mode: mode,
                                                    typing: true, divisions: [])
            XCTAssertEqual(result.layout, mode == .stacked ? .typing : .sideBySide)
        }
        let duo = WorkspaceGeometry.resolve(size: portrait, regular: true, mode: .duo, typing: false, divisions: [])
        XCTAssertEqual(duo.layout, .sideBySide)
        let fold = CGRect(x: 410, y: 0, width: 14, height: portrait.height)
        let book = WorkspaceGeometry.resolve(size: portrait, regular: true, mode: .stacked, typing: false, divisions: [fold])
        XCTAssertEqual(book.layout, .book)
        XCTAssertFalse(book.controls.intersects(fold))
    }

    func testCommandCompletionKeepsThePipelineAndSeparatesVariables() throws {
        let stage = CommandCompletion("add 7 3 | mult")
        let multiply = try XCTUnwrap(stage.candidates(3).first)
        XCTAssertEqual(stage.inserting(multiply), "add 7 3 | multiply ")
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("width = 9")
        model.submit()
        model.edit(stage.inserting(multiply))
        model.insertVariable("width")
        XCTAssertEqual(model.input, "add 7 3 | multiply $width")
        model.submit()
        XCTAssertEqual(model.last?.result, "90")
        model.edit("3")
        model.insertVariable("width")
        XCTAssertEqual(model.input, "3×$width")
        model.submit()
        XCTAssertEqual(model.last?.result, "27")
        model.edit("add 8")
        model.insertVariable("ans")
        XCTAssertEqual(model.input, "add 8 ans")
        model.submit()
        XCTAssertEqual(model.last?.result, "35")
    }

    func testShortcutBarFollowsTheSelectionAndPreservesBothSides() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("width = 4")
        model.submit()
        model.edit("π×3+2")
        model.select(model.input.range(of: "3"))
        model.insertVariable("width")
        XCTAssertEqual(model.input, "π×$width+2")
        model.insertSymbol("^")
        XCTAssertEqual(model.input, "π×$width^+2")
        model.edit("2+3×4")
        model.select(model.input.range(of: "2+3"))
        model.insertSymbol("(")
        XCTAssertEqual(model.input, "(2+3)×4")
        model.submit()
        XCTAssertEqual(model.last?.result, "20")
        model.edit("12+17")
        model.select(model.input.range(of: "12"))
        model.insertSymbol("ans")
        XCTAssertEqual(model.input, "ans+17")
        model.edit("add $ 1")
        let marker = try XCTUnwrap(model.input.firstIndex(of: " "))
        let next = model.input.index(marker, offsetBy: 2)
        model.select(next..<next)
        model.insertVariable("width")
        XCTAssertEqual(model.input, "add $width 1")
        model.submit()
        XCTAssertEqual(model.last?.result, "5")
        model.edit("add 2 3  sqrt")
        let gap = try XCTUnwrap(model.input.range(of: "  "))
        let caret = model.input.index(after: gap.lowerBound)
        model.select(caret..<caret)
        model.insertSymbol("|")
        XCTAssertEqual(model.input, "add 2 3 | sqrt")
        model.edit("3")
        model.insertSymbol("|")
        XCTAssertEqual(model.input, "3 | ")
    }

    func testCommandCompletionAtTheCursorKeepsLaterStages() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("add 4 5 | mult 3 | sqrt")
        let caret = try XCTUnwrap(model.input.range(of: "mul")).upperBound
        model.select(caret..<caret)
        let multiply = try XCTUnwrap(model.completion.candidates(1).first)
        model.complete(multiply)
        XCTAssertEqual(model.input, "add 4 5 | multiply 3 | sqrt")
        model.select(model.input.range(of: "multiply"))
        model.complete(try XCTUnwrap(OperationRegistry.shared.getOperation(name: "subtract")))
        XCTAssertEqual(model.input, "add 4 5 | subtract 3 | sqrt")
        model.edit("π×7")
        model.select(model.input.range(of: "π"))
        model.edit("7")
        XCTAssertNil(model.selection)
        model.insertSymbol("^")
        XCTAssertEqual(model.input, "7^")
        let saved = try XCTUnwrap(model.sessions.currentSession)
        model.sessions.createSession(name: "Blank")
        XCTAssertNil(model.selection)
        model.insertSymbol("[")
        XCTAssertEqual(model.input, "[")
        model.sessions.switchToSession(saved)
        XCTAssertNil(model.selection)
        XCTAssertEqual(model.input, "7^")
    }

    func testLibraryCanBuildOnAnAnswerOrContinueAnExpression() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        let root = try XCTUnwrap(OperationRegistry.shared.getOperation(name: "sqrt"))
        let multiply = try XCTUnwrap(OperationRegistry.shared.getOperation(name: "multiply"))
        let script = try XCTUnwrap(OperationRegistry.shared.getOperation(name: "run"))
        XCTAssertNil(model.continuation(for: root))
        model.edit("7+9")
        model.refreshPreview()
        XCTAssertEqual(model.continuation(for: root), "7+9 | sqrt")
        model.use(try XCTUnwrap(model.continuation(for: root)))
        model.submit()
        XCTAssertEqual(model.last?.result, "4")
        XCTAssertEqual(model.continuation(for: root), "sqrt ans")
        XCTAssertEqual(model.continuation(for: multiply), "multiply ans ")
        XCTAssertNil(model.continuation(for: script))
        model.edit("7+")
        XCTAssertNil(model.continuation(for: root))
        let quoted = CommandCompletion("eval '2+2 | sqrt'")
        XCTAssertTrue(quoted.prefix.isEmpty)
        XCTAssertFalse(quoted.acceptsName)
        XCTAssertEqual(CommandCompletion("eval '2+2 | sqrt' | mul").inserting(multiply),
                       "eval '2+2 | sqrt' | multiply ")
    }

    func testKeypadEditsWholeOperandsAndCompletesOnlyExpressions() throws {
        for (original, changed) in [
            ("sqrt(4+5)", "−sqrt(4+5)"), ("8×(4+9)", "8×−(4+9)"), ("7−3", "7−−3"),
            ("8.1e-5", "−8.1e-5"), ("2^(3+2)", "2^−(3+2)")
        ] {
            XCTAssertEqual(KeypadEdit.insert("±", into: original, continueAnswer: false), changed)
            XCTAssertEqual(KeypadEdit.insert("±", into: changed, continueAnswer: false), original)
        }
        XCTAssertEqual(KeypadEdit.insert("delete", into: "plans", continueAnswer: false), "plan")
        XCTAssertEqual(KeypadEdit.insert("delete", into: "3×asin(", continueAnswer: false), "3×")
        XCTAssertEqual(KeypadEdit.completed("sqrt(1+(2×4"), "sqrt(1+(2×4))")
        XCTAssertEqual(KeypadEdit.completed("sqrt(1+"), "sqrt(1+")
        XCTAssertEqual(KeypadEdit.completed("x = sqrt(9"), "x = sqrt(9")
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("sqrt(9")
        model.submit()
        XCTAssertNotNil(model.error)
        model.submit(keypad: true)
        XCTAssertEqual(model.last?.command, "sqrt(9)")
        XCTAssertEqual(model.last?.result, "3")
    }

    func testPostfixKeysKeepTheirOperandTogether() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("width = 50")
        model.submit()
        for (input, key, expected) in [
            ("1÷50", "%", "2"), ("1÷$width", "%", "2"),
            ("1÷sqrt(25)", "%", "20"), ("1÷5e-1", "%", "200"),
            ("−3", "x²", "9"), ("8÷−2", "x²", "2"), ("$width", "x²", "2500"),
            ("$width", "2", "100"), ("2×$width", "()", "100")
        ] {
            model.edit(input)
            model.press(key)
            if key == "()" { model.press("1"); model.press("()") }
            model.submit()
            XCTAssertNil(model.error, input)
            XCTAssertEqual(model.last?.result, expected, input)
        }
        XCTAssertEqual(KeypadEdit.insert(".", into: "$width2", continueAnswer: false), "$width2×0.")
        XCTAssertEqual(KeypadEdit.insert("%", into: "", continueAnswer: true), "(ans÷100)")
    }

    func testPostfixKeysPreserveAssignmentNamesAndSpacedSubtraction() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        for (input, key, expected) in [
            ("rate=50", "%", 0.5), ("principal=12", "±", -12), ("days=-3", "x²", 9),
            ("factor=4", "!", 24), ("growth=−2", "±", 2), ("amount=-3.5e-2", "±", 0.035),
            ("7 -3", "±", 10), ("7 -3", "x²", -2), ("7 -3", "%", 6.97),
            ("7 - 3", "x²", -2), ("7 - 3", "±", 10), ("8 -3.5e-1", "±", 8.35),
            ("7 + -3", "x²", 16), ("gain=7 -3", "±", 10), ("7 -3 -2", "±", 6),
            ("multiply 7 -3", "±", 21), ("sqrt -9", "±", 3), ("sqrt(7 -3", "±", sqrt(10.0))
        ] {
            model.edit(input)
            model.press(key)
            model.submit(keypad: true)
            XCTAssertNil(model.error, input)
            let actual = try XCTUnwrap(model.last?.value?.scalar, input)
            XCTAssertEqual(actual, expected, accuracy: 1e-12, input)
            if let equals = input.firstIndex(of: "=") {
                let name = String(input[..<equals])
                XCTAssertEqual(VariableStore.shared.get(name: name)?.scalar, actual, input)
            }
        }
    }

    func testNextKeyAppliesToTheSquareInsteadOfItsExponent() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        for (keys, expected) in [
            (["2", "x²", "!"], "24"),
            (["2", "x²", "%"], "0.04"),
            (["2", "x²", "3"], "12"),
            (["2", "x²", "x²", "x²"], "256"),
            (["3", "+", "2", "x²", "±"], "-1"),
            (["2", "±", "x²", "3"], "12")
        ] {
            for key in keys { model.press(key) }
            model.submit(keypad: true)
            XCTAssertNil(model.error, keys.joined())
            XCTAssertEqual(model.last?.result, expected, keys.joined())
        }
        // Explicitly typed powers remain right-associative.
        model.edit("2^3^2")
        model.submit()
        XCTAssertEqual(model.last?.result, "512")
    }

    func testComplexAnswersContinueOnTheKeypadAndCopyAsTerminalSyntax() throws {
        let model = CalculatorViewModel(sessions: try makeManager())
        model.edit("3+4j")
        model.refreshPreview()
        XCTAssertEqual(model.preview?.displayed(places: 2), "3 + 4i")
        model.submit()
        XCTAssertEqual(model.last?.copyText, "(3.0+4.0j)")
        let absolute = try XCTUnwrap(OperationRegistry.shared.getOperation(name: "abs"))
        let root = try XCTUnwrap(OperationRegistry.shared.getOperation(name: "sqrt"))
        XCTAssertEqual(model.continuation(for: absolute), "abs ans")
        XCTAssertNil(model.continuation(for: root))
        model.press("×")
        model.press("2")
        XCTAssertEqual(model.input, "ans×2")
        model.submit(keypad: true)
        XCTAssertEqual(model.last?.result, "6 + 8i")
        let copied = try XCTUnwrap(model.last?.copyText)
        model.edit("abs" + copied)
        model.submit()
        XCTAssertEqual(model.last?.result, "10")
        XCTAssertEqual(KeypadEdit.insert("2", into: "4j", continueAnswer: false), "4j×2")
        XCTAssertEqual(KeypadEdit.insert("x²", into: "4j", continueAnswer: false), "(4j^2)")
        let fraction = OperationResult.complex(real: 1.25, imaginary: -2.125)
        XCTAssertEqual(fraction.displayed(places: 1), "1.2 − 2.1i")
        XCTAssertEqual(fraction.copyText, "(1.25-2.125j)")
    }

    func testSavingAnOldResultDoesNotReplaceTheAnswerOrDraft() throws {
        let manager = try makeManager()
        let model = CalculatorViewModel(sessions: manager)
        let original = try XCTUnwrap(manager.currentSession)
        let store = VariableStore.shared
        defer { store.unset(name: "sharedSize") }
        model.edit("1/3")
        model.submit()
        let value = try XCTUnwrap(model.last?.value)
        model.edit("8*7")
        model.submit()
        model.edit("9 + ")
        let count = manager.history.entries.count
        try model.saveVariable(value, named: "third", shared: false)
        try model.saveVariable(.number(2), named: "sharedSize", shared: true)
        XCTAssertEqual(store.get(name: "third")?.scalar, 1.0 / 3)
        XCTAssertEqual(model.input, "9 + ")
        XCTAssertEqual(model.engine.lastResult.scalar, 56)
        XCTAssertEqual(manager.history.entries.count, count)
        for invalid in ["", "Ans", "π", "7up", "has space", "add", "third", "sharedSize", String(repeating: "a", count: 81)] {
            XCTAssertThrowsError(try model.saveVariable(.number(1), named: invalid, shared: false), invalid)
        }
        XCTAssertThrowsError(try model.saveVariable(.number(.nan), named: "bad", shared: false))
        XCTAssertThrowsError(try model.saveVariable(.string("hi"), named: "label", shared: false))
        XCTAssertNil(store.get(name: "bad"))
        XCTAssertTrue(store.isShared("sharedSize"))
        XCTAssertEqual(NotebookTransfer.terminal(original).values["third"]?.scalar, 1.0 / 3)
        XCTAssertNil(NotebookTransfer.terminal(original).values["sharedSize"])
        manager.createSession(name: "Other")
        XCTAssertNil(store.get(name: "third"))
        XCTAssertEqual(store.get(name: "sharedSize")?.scalar, 2)
        store.set(name: "sharedSize", value: .number(3))
        XCTAssertFalse(store.isShared("sharedSize"))
        store.unset(name: "sharedSize")
        XCTAssertTrue(store.isShared("sharedSize"))
        manager.switchToSession(original)
        XCTAssertEqual(store.get(name: "third")?.scalar, 1.0 / 3)
        XCTAssertEqual(model.input, "9 + ")
        XCTAssertEqual(model.engine.lastResult.scalar, 56)
        XCTAssertEqual(OperationResult.matrix([[1, 2], [3, 4]]).summary(places: 2), "Matrix · 2 × 2")
    }

    func testMemoryIsLocalSupportsEditingAndRejectsInvalidDrafts() throws {
        let manager = try makeManager()
        let model = CalculatorViewModel(sessions: manager)
        let first = try XCTUnwrap(manager.currentSession)
        model.edit("3×(1+2)")
        model.memory("MS")
        XCTAssertEqual(first.calculatorMemory, 9)
        XCTAssertEqual(model.input, "3×(1+2)")
        XCTAssertTrue(model.history.entries.isEmpty)
        model.edit("2")
        model.memory("M−")
        XCTAssertEqual(first.calculatorMemory, 7)
        model.edit("1÷0")
        model.memory("M+")
        XCTAssertNotNil(model.error)
        XCTAssertEqual(first.calculatorMemory, 7)
        model.edit("2+")
        model.memory("MR")
        model.submit()
        XCTAssertEqual(model.last?.result, "9")
        model.memory("M+")
        XCTAssertEqual(first.calculatorMemory, 16)
        let other = manager.createSession(name: "Other")
        manager.switchToSession(other)
        XCTAssertNil(manager.currentSession?.calculatorMemory)
        manager.switchToSession(first)
        XCTAssertEqual(manager.currentSession?.calculatorMemory, 16)
        model.memory("MC")
        XCTAssertNil(first.calculatorMemory)
    }

    func testKeypadAndErrorRecovery() throws {
        let manager = try makeManager()
        let vm = CalculatorViewModel(sessions: manager)
        for key in ["7", "+", "9", "×", "2"] { vm.press(key) }
        vm.submit()
        XCTAssertEqual(vm.last?.result, "25")
        vm.press("×")
        vm.press("4")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "100")
        vm.edit("8÷0")
        vm.submit()
        XCTAssertEqual(vm.input, "8÷0")
        XCTAssertNotNil(vm.error)
        XCTAssertEqual(vm.engine.lastResult.scalar, 100)
        vm.press("delete")
        vm.press("4")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "2")
        vm.press("AC")
        for key in ["sqrt(", "9", "()", "+", "0", ".", ".", "5"] { vm.press(key) }
        XCTAssertEqual(vm.input, "sqrt(9)+0.5")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "3.5")
        XCTAssertEqual(vm.history.entries.count, 4)
        vm.edit("50")
        vm.press("%")
        vm.submit()
        XCTAssertEqual(vm.last?.result, "0.5")
    }

    func testTabletAndFoldLayoutSamples() async throws {
        // Hosted samples exercise the production view at deterministic window
        // sizes. They supplement the real device XCUITest screenshots.
        let manager = try makeManager()
        let model = CalculatorViewModel(sessions: manager)
        for command in ["radius = 6", "pi * radius^2", "ans / 4", "plot sin -6 6"] {
            model.edit(command)
            model.submit()
        }
        let configurations: [(String, CGSize, [CGRect])] = [
            ("20-book", CGSize(width: 764, height: 642), [CGRect(x: 374, y: 0, width: 16, height: 642)]),
            ("21-tabletop", CGSize(width: 848, height: 676), [CGRect(x: 0, y: 328, width: 848, height: 20)]),
            ("22-small", CGSize(width: 320, height: 510), []),
            ("23-wide", CGSize(width: 1024, height: 770), []),
            // The Duo simulator reports a 2007 x 2853 inner panel at 3x.
            // These synthetic regions exercise both axes without device IDs.
            ("26-book", CGSize(width: 951, height: 669), [CGRect(x: 455, y: 0, width: 40, height: 669)]),
            ("27-tabletop", CGSize(width: 669, height: 951), [CGRect(x: 0, y: 455, width: 669, height: 40)])
        ]
        for (name, size, divisions) in configurations {
            let view = CalculatorView(testDivisions: divisions)
                .environment(model)
                .environment(manager)
                .environment(\.horizontalSizeClass, size.width >= 640 ? .regular : .compact)
                .environment(\.palette, MathCLITheme.default.palette(.light))
                .defaultAppStorage(WorkspaceDefaults.current)
                .frame(width: size.width, height: size.height)
            try await attachLayout(view, size: size, name: name)
        }
    }

    private func makeManager() throws -> SessionManager {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        retainedContainer = container
        return SessionManager(modelContext: container.mainContext)
    }
}

extension XCTestCase {
    /// Capture the production SwiftUI hierarchy at a specific window size.
    /// A hosted attachment is distinct from an XCUIScreen simulator capture.
    @MainActor
    func attachLayout<Content: View>(_ view: Content, size: CGSize, name: String, scale: CGFloat = 2,
                                     ready: ((UIImage) -> Bool)? = nil) async throws {
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        // A detached host can lay out static content without starting
        // SwiftUI's .task. Give async views a real appearance lifecycle,
        // preserving the requested viewport even in a larger iPad scene.
        var window: UIWindow?
        if ready != nil {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = try XCTUnwrap(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
            let fixture = UIWindow(windowScene: scene)
            let parent = UIViewController()
            fixture.rootViewController = parent
            parent.addChild(host)
            parent.view.addSubview(host.view)
            host.didMove(toParent: parent)
            fixture.isHidden = false
            window = fixture
        }
        defer {
            window?.isHidden = true
            window?.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(160))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        func capture() -> UIImage {
            host.view.layoutIfNeeded()
            return renderer.image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
        }
        var image = capture()
        if let ready {
            let deadline = ContinuousClock.now + .seconds(8)
            while !ready(image) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
                image = capture()
            }
            XCTAssertTrue(ready(image), "\(name) did not render the expected content")
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
