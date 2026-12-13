import XCTest
@testable import MathCLI

@MainActor
final class ScientificTests: XCTestCase {
    // Scientific calculations share an answer within one test but never
    // inherit or mutate a notebook left open by another SwiftData fixture.
    private static func scratch() -> OperationExecutor {
        let defaults = UserDefaults(suiteName: "MathCLI.Science." + UUID().uuidString)!
        return OperationExecutor(variableStore: VariableStore(defaults: defaults),
                                 functionRegistry: FunctionRegistry(defaults: defaults))
    }

    func testEveryLayerBuildsExecutableExpressions() throws {
        let engine = Self.scratch()
        let multiple = ["atan2": "3,4", "logᵦ": "8,2", "nCr": "5,2", "nPr": "5,2",
                        "mod": "7,2", "gcd": "10,5", "lcm": "6,8", "s": "2,4,6", "s²": "2,4,6",
                        "Σ": "2,4,6", "Π": "2,4,6", "mean": "2,4,6", "med": "2,4,6",
                        "min": "2,4,6", "max": "2,4,6", "range": "2,4,6"]
        let postfix = ["x²": "", "x³": "", "!": "", "1/x": "", "%": "", "^": "2", "EE": "3", "ⁿ√": "2"]
        let unary = ["asin": "0.5", "acos": "0.5", "atanh": "0.5", "acosh": "2"]
        let layers = ScientificLayer.allCases
        XCTAssertEqual(layers.count, 8)
        for layer in layers {
            XCTAssertEqual(Set(layer.keys).count, 10, layer.name)
            for key in layer.keys where !["MC", "MR", "MS", "M+", "M−", ","].contains(key) {
                let token = ScientificLayer.token(key, degrees: false)
                let input = KeypadEdit.insert(token, into: postfix[key] == nil ? "" : "4", continueAnswer: false)
                let rest = postfix[key] ?? multiple[key] ?? unary[key] ?? (layer == .constants || key == "π" || key == "e" ? "" : "2")
                let text = KeypadEdit.completed(input + rest)
                let result = try? engine.execute(command: text)
                XCTAssertEqual(result?.isNumericAnswer, true, "\(key) · \(text)")
            }
        }
    }

    func testAngleReadoutKeepsThePortableCommandUnderneath() {
        XCTAssertEqual(KeypadEdit.readout("sin(to_radians("), "sin(")
        XCTAssertEqual(KeypadEdit.readout("sin(to_radians(30"), "sin(30°)")
        XCTAssertEqual(KeypadEdit.readout("3×cos(to_radians(60))"), "3×cos(60°)")
        XCTAssertEqual(KeypadEdit.readout("to_degrees(asin(ans))"), "asin°(ans)")
        XCTAssertEqual(KeypadEdit.readout("my_sin(to_radians(30))"), "my_sin(to_radians(30))")
        XCTAssertEqual(KeypadEdit.readout("sin(to_radians(15+15))"), "sin((15+15)°)")
        XCTAssertEqual(KeypadEdit.readout("run 'cos(to_radians(45))'"), "run 'cos(to_radians(45))'")
    }

    func testMemoryUsesACompleteOperandAndPreservesFullPrecision() throws {
        let engine = Self.scratch()
        let saved = try KeypadEdit.memory("MS", current: nil, input: "1÷3", engine: engine)
        XCTAssertEqual(try XCTUnwrap(saved), 1.0 / 3, accuracy: 1e-15)
        let text = try KeypadEdit.recall(saved, into: "3")
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: text).scalar), 1, accuracy: 1e-15)
        let added = try KeypadEdit.memory("M+", current: saved, input: "", engine: engine)
        let subtracted = try KeypadEdit.memory("M−", current: added, input: "sqrt(4", engine: engine)
        XCTAssertEqual(try XCTUnwrap(subtracted), -2 / 3, accuracy: 1e-15)
        let cleared = try KeypadEdit.memory("MC", current: subtracted, input: "", engine: engine)
        XCTAssertEqual(cleared, nil)
    }

    func testAnglesAreExplicitInReusableExpressions() throws {
        let engine = Self.scratch()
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
        let engine = Self.scratch()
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
