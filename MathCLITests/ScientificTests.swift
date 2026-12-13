import XCTest
@testable import MathCLI

@MainActor
final class ScientificTests: XCTestCase {
    func testAnglesAreExplicitInReusableExpressions() throws {
        let engine = OperationExecutor()
        let sine = ScientificLayer.token("sin", degrees: true)
        let stored = KeypadEdit.completed(sine + "30")
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: stored).scalar), 0.5, accuracy: 1e-12)
        let inverse = ScientificLayer.token("asin", degrees: true)
        let reverse = KeypadEdit.insert(inverse, into: "", continueAnswer: true)
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: reverse).scalar), 30, accuracy: 1e-10)
        XCTAssertEqual(KeypadEdit.insert("delete", into: "5×" + inverse, continueAnswer: false), "5×")
        let radians = ScientificLayer.token("sin", degrees: false)
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: radians + "pi/2)").scalar), 1, accuracy: 1e-12)
        let hyperbolic = ScientificLayer.token("sinh", degrees: true)
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: hyperbolic + "1)").scalar), sinh(1.0), accuracy: 1e-12)
    }

    func testPowersReciprocalsConstantsAndMultiArgumentKeys() throws {
        let engine = OperationExecutor()
        let cases: [([String], Double)] = [
            (["2", "×", "3", "x³"], 54.0),
            (["4", "÷", "2", "1/x"], 8),
            (["2", "±", "x³", "±"], 8),
            (["2", "e", "3"], 6 * M_E),
            (["2", "tau", "2"], 8 * Double.pi),
            (["2", "golden_ratio", "()", "1"], 1 + sqrt(5)),
            (["1", "EE", "±", "3"], 0.001),
            (["combinations(", "5", ",", "2"], 10),
            (["mean(", "2", ",", "4", ",", "9"], 5),
            (["cbrt(", "±", "8"], -2),
            (["log10(", "1", "0", "0"], 2)
        ]
        for (keys, want) in cases {
            let text = keys.reduce("") { KeypadEdit.insert($1, into: $0, continueAnswer: false) }
            let value = try engine.execute(command: KeypadEdit.completed(text))
            XCTAssertEqual(try XCTUnwrap(value.scalar), want, accuracy: 1e-10, text)
        }
        XCTAssertEqual(KeypadEdit.insert("delete", into: "3×atanh(", continueAnswer: false), "3×")
        XCTAssertEqual(KeypadEdit.insert("delete", into: "3×golden_ratio", continueAnswer: false), "3×")
        XCTAssertEqual(KeypadEdit.insert("1/x", into: "", continueAnswer: true), "(1÷ans)")
        XCTAssertEqual(KeypadEdit.insert("x³", into: "", continueAnswer: true), "(ans^3)")
    }
}
