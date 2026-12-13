import XCTest
@testable import MathCLI

final class TerminalParityTests: XCTestCase {
    @MainActor
    private func read() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Terminal", withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @MainActor
    private func newEngine() -> OperationExecutor {
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        return OperationExecutor()
    }

    private func equal(_ a: Any, _ b: Any, command: String, absolute: Double = 0) {
        if let a = a as? [Any], let b = b as? [Any] {
            XCTAssertEqual(a.count, b.count, command)
            for (x, y) in zip(a, b) { equal(x, y, command: command, absolute: absolute) }
        } else if let a = a as? [String: Any], let b = b as? [String: Any] {
            XCTAssertEqual(Set(a.keys), Set(b.keys), command)
            for (key, x) in a {
                if let y = b[key] { equal(x, y, command: command, absolute: absolute) }
            }
        } else if let a = a as? NSNumber, let b = b as? NSNumber {
            XCTAssertEqual(CFGetTypeID(a) == CFBooleanGetTypeID(), CFGetTypeID(b) == CFBooleanGetTypeID(), command)
            XCTAssertEqual(a.doubleValue, b.doubleValue, accuracy: max(absolute, abs(b.doubleValue) * 1e-10), command)
        } else if let a = a as? String, let b = b as? String {
            XCTAssertEqual(a, b, command)
        } else {
            XCTFail("\(command) returned \(a), expected \(b)")
        }
    }

    @MainActor
    private func check(_ row: [String: Any], with engine: OperationExecutor, absolute: Double = 0) throws {
        let input = try XCTUnwrap(row["input"] as? String)
        if row["error"] as? Bool == true {
            XCTAssertThrowsError(try engine.execute(command: input), input)
            return
        }
        let value: OperationResult
        do { value = try engine.execute(command: input) }
        catch { return XCTFail("\(input) · \(error.localizedDescription)") }
        guard let expected = row["value"] else { return }
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        let tagged = try XCTUnwrap(json as? [String: [String: Any]])
        let payload = try XCTUnwrap(tagged.values.first)
        let actual: Any = payload["_0"] ?? payload
        if row["complex"] != nil, let pair = expected as? [Double] {
            equal(actual, ["real": pair[0], "imaginary": pair[1]], command: input, absolute: absolute)
        } else if input.hasPrefix("eigenvalues ") {
            equal(try XCTUnwrap(actual as? [Double]).sorted(), try XCTUnwrap(expected as? [Double]).sorted(), command: input)
        } else if input.hasPrefix("eigenvectors ") {
            // A column's sign and the solver's ordering are both arbitrary.
            let a = try XCTUnwrap(actual as? [[Double]])
            guard a.count == 2, a.allSatisfy({ $0.count == 2 }) else { return XCTFail(input) }
            for i in 0..<2 {
                XCTAssertEqual(hypot(a[0][i], a[1][i]), 1, accuracy: 1e-10)
                XCTAssertEqual(abs(a[0][i]), abs(a[1][i]), accuracy: 1e-10)
            }
            XCTAssertEqual(a[0][0] * a[0][1] + a[1][0] * a[1][1], 0, accuracy: 1e-10)
        } else {
            equal(actual, expected, command: input, absolute: absolute)
        }
    }

    @MainActor
    func testPipelinePreviewNeverCommitsEvenAPartialEdit() throws {
        let engine = newEngine()
        _ = try engine.execute(command: "19")
        let preview = engine.previewSteps("add 2 3 | multiply 4 | subtract 6")
        XCTAssertEqual(preview.map(\.command), ["add 2 3", "multiply 4", "subtract 6"])
        XCTAssertEqual(preview.compactMap { $0.result.scalar }, [5, 20, 14])
        for draft in ["add 2 3 | set future", "4 | divide 0", "clear_vars", "total = 100", "run budget.mathcli"] {
            XCTAssertTrue(engine.previewSteps(draft).isEmpty)
        }
        XCTAssertEqual(engine.lastResult.scalar, 19)
        XCTAssertFalse(VariableStore.shared.exists(name: "future"))
        XCTAssertFalse(VariableStore.shared.exists(name: "total"))
    }

    @MainActor
    func testConditionsRetainTypedValuesAndUnsetRevealsSharedBindings() throws {
        let engine = newEngine()
        func run(_ command: String) throws -> String { try engine.execute(command: command).description }
        XCTAssertEqual(try run("set code '001'"), "\"001\"")
        XCTAssertEqual(try run("is_string $code"), "true")
        XCTAssertEqual(try run("is_string 1"), "false")
        XCTAssertEqual(try run("eq 3.00000000001 3"), "false")
        XCTAssertEqual(try run("neq word false"), "true")
        XCTAssertEqual(try run("not yes"), "false")
        XCTAssertEqual(try run("and 2 -1"), "true")
        XCTAssertEqual(try run("if no true false | is_bool"), "true")
        XCTAssertEqual(try run("if 1 $code 0"), "\"001\"")
        XCTAssertThrowsError(try run("if word 0 1"))
        XCTAssertEqual(try run("persist sharedTest 24"), "24")
        defer { VariableStore.shared.unset(name: "sharedTest") }
        XCTAssertThrowsError(try run("persist ans"))
        XCTAssertEqual(try run("sharedTest = 2"), "2")
        _ = try run("unset sharedTest")
        XCTAssertEqual(try run("get sharedTest"), "24")
        let next = newEngine()
        XCTAssertNil(next.lastResult.scalar)
        XCTAssertEqual(try next.execute(command: "get sharedTest").scalar, 24)
        XCTAssertEqual(try XCTUnwrap(next.execute(command: "integrate 'sqrt(x)' 0 1").scalar), 2.0 / 3, accuracy: 1e-10)
    }

    @MainActor
    func testTerminalSamplesThroughInputParser() throws {
        let samples = try XCTUnwrap(read()["samples"] as? [[String: Any]])
        XCTAssertEqual(samples.count, 199)
        let engine = newEngine()
        for row in samples { try check(row, with: engine) }
    }

    @MainActor
    func testInlineDataUsesTheSameQuartilesNullMarkersAndMovingWindowAsTheCLI() throws {
        let engine = newEngine()
        func run(_ command: String) throws -> OperationResult { try engine.execute(command: command) }
        let summary = try run("describe_data -1 -4 -8").description
        XCTAssertTrue(summary.contains("25%: -6.0"))
        XCTAssertTrue(summary.contains("75%: -2.5"))
        XCTAssertEqual(try run("detect_outliers 0.25 -0.5 0.25 0.75").description, "[-0.5]")
        XCTAssertTrue(try run("time_series_analysis -1 -1").description.contains("x - 1.0"))
        XCTAssertEqual(try run("missing_values 1 nan NA None NULL ordinary").scalar, 4)
        XCTAssertEqual(try run("fill_nulls -9 1 NaN 3").description, "[1, -9, 3]")
        XCTAssertThrowsError(try run("sort_data maybe 1 3"))
        XCTAssertThrowsError(try run("data_info unknown_table"))
        XCTAssertEqual(try run("mean 1e20 1 -1e20").scalar, 1.0 / 3)
        XCTAssertEqual(try run("mean 1e308 1e308").scalar, 1e308)
        guard case let .array(means) = try run("rolling_mean 3 1e20 1 -1e20 4 1e20"),
              case let .array(scaled) = try run("normalize_data -1e308 0 1e308") else {
            return XCTFail("Expected numeric arrays")
        }
        XCTAssertEqual(means, [1.0 / 3, -1e20 / 3, 4.0 / 3])
        XCTAssertEqual(scaled, [0, 0.5, 1])
    }

    @MainActor
    func testScriptAssignmentsAreScopedAndOnlyExplicitPersistenceSurvives() throws {
        let engine = newEngine()
        func run(_ source: String) throws -> OperationResult { try engine.execute(command: source) }
        _ = try run("radius = 12")
        XCTAssertEqual(try run("eval 'set radius 8; multiply $radius 5'").scalar, 40)
        XCTAssertEqual(engine.lastResult.scalar, 40)
        XCTAssertThrowsError(try run("eval 'set radius 0; divide 1 0'"))
        XCTAssertEqual(engine.lastResult.scalar, 40)
        XCTAssertEqual(try run("get radius").scalar, 12)
        XCTAssertEqual(try run("eval 'clear_vars false; get radius'").scalar, 12)
        XCTAssertThrowsError(try run("eval 'ans + 1'"))
        XCTAssertEqual(try run("eval '2+3; ans * 9'").scalar, 45)
        XCTAssertEqual(try run("eval 'persist fromTest 42; get fromTest'").scalar, 42)
        defer { VariableStore.shared.unset(name: "fromTest") }
        XCTAssertEqual(VariableStore.shared.sharedValues["fromTest"]?.scalar, 42)
    }

    @MainActor
    func testNestedFilesResolveFromTheCallingScriptAndProtectTheNotebook() throws {
        let engine = newEngine()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ file: String, _ data: String) throws -> String {
            let url = folder.appendingPathComponent(file)
            try data.write(to: url, atomically: true, encoding: .utf8)
            return "run \"\(url.path)\""
        }
        let script = try write("outer.mathcli", "a = 7\nrun inner.mathcli\nget a")
        _ = try write("inner.mathcli", "\u{feff}a = 6\r\na * 2\r\n")
        let loop = try write("loop.mathcli", "run loop.mathcli")
        _ = try engine.execute(command: "a = 19")
        let output = try engine.execute(command: script + " true").argument
        XCTAssertTrue(output.contains("[2] run inner.mathcli"))
        XCTAssertTrue(output.contains("= 12"))
        XCTAssertTrue(output.hasSuffix("→ 7"))
        XCTAssertEqual(try engine.execute(command: "get a").scalar, 19)
        XCTAssertThrowsError(try engine.execute(command: script + " wrong"))
        XCTAssertThrowsError(try engine.execute(command: loop)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Recursive script"))
        }
        XCTAssertEqual(engine.lastResult.scalar, 19)
    }

    @MainActor
    func testNumericCategoriesAndUnobservedCombinations() throws {
        let engine = newEngine()
        let id = try XCTUnwrap(VariableStore.shared.getCurrentSession())
        defer { TableLibrary.shared.removeSession(id) }
        let data = DataFrame(columns: ["city", "bucket", "amount"], data: [
            ["A", "10", "1"], ["A", "2", nil], ["B", "1", "3"], ["B", "2", "5"]
        ])
        try TableLibrary.shared.store(data, as: "prices")
        func frame(_ source: String) throws -> DataFrame {
            guard case let .dataFrame(value) = try engine.execute(command: source) else {
                throw OperationError.executionError(source)
            }
            return value
        }
        let cross = try frame("crosstab prices city bucket")
        XCTAssertEqual(cross.columns, ["city", "1", "2", "10"])
        XCTAssertEqual(cross.data[0], ["A", "0", "1", "1"])
        let totals = try frame("pivot_table prices amount city bucket sum")
        XCTAssertEqual(totals.data[0], ["A", nil, "0", "1"])
        XCTAssertEqual(totals.data[1], ["B", "3", "5", nil])
        let groups = try frame("groupby prices bucket sum")
        XCTAssertEqual(groups.data.map { $0[0] }, ["1", "2", "10"])
        _ = try frame("bin_data prices amount 3 bins")
        XCTAssertEqual(try frame("bin_data bins amount 2").columns.count, 4)
    }

    @MainActor
    func testDecimalRoundingMatchesTheTerminalNearTiesAndAtScale() throws {
        let engine = newEngine()
        for (command, expected) in [
            ("round 2.675 2", 2.67), ("round(0.05,1)", 0.1), ("round -0.15 1", -0.1),
            ("round 0.125 2", 0.12), ("round 0.375 2", 0.38), ("round -3.5", -4),
            ("round 25 -1", 20), ("round -35 -1", -40), ("round 500 -3", 0),
            ("round 500.1 -3", 1000), ("round 9e99 255", 9e99), ("round 1.739e308 -307", 1.7e308),
            ("round 7.3 400", 7.3), ("round 1e308 -309", 0)
        ] {
            XCTAssertEqual(try engine.execute(command: command).scalar, expected, command)
        }
        XCTAssertThrowsError(try engine.execute(command: "round 1.75e308 -308"))
    }

    @MainActor
    func testVarianceAndCorrelationAreStableAcrossOffsetsAndUnits() throws {
        let engine = newEngine()
        func result(_ input: String) throws -> Double {
            try XCTUnwrap(engine.execute(command: input).scalar, input)
        }
        // The midpoint lies between representable numbers. Rounding it
        // before centering would double the variance.
        XCTAssertEqual(try result("variance 1e16 10000000000000002"), 2)
        XCTAssertEqual(try result("zscore 1.2 1e18 -1e18 1 1 2") * 1e18, 0.4 * sqrt(2), accuracy: 1e-14)
        XCTAssertEqual(try result("pop_variance 1e16 10000000000000002"), 1)
        XCTAssertEqual(try result("std_dev 1e16 10000000000000002"), sqrt(2))
        XCTAssertEqual(try result("pop_variance -1e154 1e154"), 1e308)
        XCTAssertEqual(try result("correlation 2 1e16 10000000000000002 10000000000000002 1e16"), -1)
        XCTAssertEqual(try result("correlation 2 -1e154 1e154 1e154 -1e154"), -1)
        XCTAssertEqual(try result("correlation 3 1e-144 2e-144 3e-144 3e-144 1e-144 2e-144"), -0.5, accuracy: 1e-14)
        XCTAssertEqual(try result("correlation_matrix [1e99,2e99,3e99] [3e99,1e99,2e99]"), -0.5, accuracy: 1e-14)
        XCTAssertEqual(try result("covariance 3 1e120 2e120 3e120 3e-120 1e-120 2e-120"), -0.5, accuracy: 1e-14)
        let previous = engine.lastResult.scalar
        for command in ["correlation 3 1 1 1 1 2 3", "correlation 3 1 2 3 1 1 1",
                        "correlation_matrix [1,2,3] [3,3,3]", "linear_regression 3 1 1 1 1 2 3"] {
            XCTAssertThrowsError(try engine.execute(command: command), command) { error in
                guard case OperationError.constantSeries = error else {
                    return XCTFail("Unexpected error for \(command): \(error)")
                }
            }
            XCTAssertEqual(engine.lastResult.scalar, previous, command)
        }
        // Covariance is defined even when correlation is not.
        XCTAssertEqual(try result("covariance 3 1 1 1 1 2 3"), 0)
    }

    @MainActor
    func testDomainBoundariesAndTiedModes() throws {
        let engine = newEngine()
        func scalar(_ command: String) throws -> Double {
            try XCTUnwrap(engine.execute(command: command).scalar, command)
        }
        XCTAssertEqual(try scalar("mode 7 3 7 3 10"), 3)
        XCTAssertEqual(try scalar("mode 7 3 1 8"), 1)
        XCTAssertEqual(try scalar("binomial 3 8"), 0)
        XCTAssertEqual(try scalar("prime_count -8"), 0)
        XCTAssertEqual(try scalar("pythagorean 0 4"), 4)
        XCTAssertEqual(try scalar("geometric_mean 1e250 1e250") / 1e250, 1, accuracy: 1e-10)
        XCTAssertEqual(try scalar("harmonic_mean 1e-310 1e-310"), 1e-310)
        XCTAssertEqual(try scalar("pythagorean 3e200 4e200") / 1e200, 5, accuracy: 1e-10)
        XCTAssertEqual(try scalar("kelvin_to_celsius 0"), -273.15, accuracy: 1e-10)
        for command in ["combinations 3 8", "binomial -1 2", "prime_factors 1", "pythagorean -1 2",
                        "pythagorean_side 3 0", "pythagorean_side 2 2", "geometric_mean 1 0 2",
                        "harmonic_mean -2 -1 0", "polar_to_rect -1 0.5", "kelvin_to_celsius -1",
                        "kelvin_to_fahrenheit -10"] {
            XCTAssertThrowsError(try engine.execute(command: command), command)
        }
        XCTAssertEqual(engine.lastResult.scalar, -273.15)
    }

    @MainActor
    func testTerminalWorkflows() throws {
        let workflows = try XCTUnwrap(read()["cases"] as? [[String: Any]])
        XCTAssertEqual(workflows.count, 23)
        var count = 0
        for scenario in workflows {
            let engine = newEngine()
            for row in try XCTUnwrap(scenario["steps"] as? [[String: Any]]) {
                try check(row, with: engine, absolute: 1e-10)
                count += 1
            }
        }
        XCTAssertEqual(count, 88)
    }

    @MainActor
    func testTerminalRootBindingAndExpressionCollections() throws {
        let engine = newEngine()
        XCTAssertEqual(try engine.execute(command: "√(9)!").scalar, 6)
        XCTAssertEqual(try XCTUnwrap(engine.execute(command: "√9!").scalar), sqrt(362_880), accuracy: 1e-10)
        XCTAssertThrowsError(try engine.execute(command: "√(-4)^2"))
        XCTAssertEqual(try engine.execute(command: "sizes = [2+1, 2^2, 3!]").description, "[3, 4, 6]")
        XCTAssertEqual(try engine.execute(command: "sum(sizes)").scalar, 13)
        XCTAssertEqual(try engine.execute(command: "median((1,2,9))").scalar, 2)
        XCTAssertEqual(try engine.execute(command: "gcd([48,18,24])").scalar, 6)
        XCTAssertEqual(try engine.execute(command: "lcm 12 18 24").scalar, 72)
        XCTAssertEqual(try engine.execute(command: "lcm -6").scalar, 6)
        XCTAssertEqual(try engine.execute(command: "lcm 9223372036854775807 2 0").scalar, 0)
        XCTAssertEqual(try engine.execute(command: "det([[1,2],[3,4]])").scalar, -2)
        for invalid in ["[1,,2]", "mean([1,2],3)", "sqrt([9])", "sum([1,2],[3,4])",
                        "gcd", "lcm", "gcd(2,3.5)", "sum([1,clear_vars()])", "[[1],[2,3]]"] {
            XCTAssertThrowsError(try engine.execute(command: invalid), invalid)
            XCTAssertEqual(engine.lastResult.scalar, -2)
        }
        XCTAssertEqual(try engine.execute(command: "max(sizes)").scalar, 6)
    }

    @MainActor
    func testComplexExpressionsStayTypedAcrossPipelinesAndFunctions() throws {
        let engine = newEngine()
        func check(_ input: String, _ r: Double, _ i: Double) throws {
            guard case .complex(let real, let imaginary) = try engine.execute(command: input) else {
                return XCTFail("Expected a complex answer for \(input)")
            }
            XCTAssertEqual(real, r, accuracy: 1e-12, input)
            XCTAssertEqual(imaginary, i, accuracy: 1e-12, input)
        }
        try check("z = 2+3j", 2, 3)
        try check("ans * 2", 4, 6)
        try check("z | add 4 | divide 3", 2, 1)
        try check("cadd(1,2,3,4)", 4, 6)
        try check("(1+3j) * (1-3j)", 10, 0)
        try check("1j^2", -1, 0)
        try check("(-4)^0.5", 0, 2)
        try check("1e250j / 1e250j", 1, 0)
        try check("1e-250j / 1e-250j", 1, 0)
        _ = try engine.execute(command: "def twice v = multiply $v 2")
        try check("twice $z", 4, 6)
        try check("twice(3-4j)", 6, -8)
        XCTAssertEqual(engine.preview("abs(ans)")?.scalar, 10)
        XCTAssertEqual(engine.lastResult.argument, "(6.0-8.0j)")
        for invalid in ["sqrt(-4)", "1j % 2", "2j!", "0j^(-1)", "2j / 0", "sqrt(1+2j)", "1e700j"] {
            XCTAssertThrowsError(try engine.execute(command: invalid), invalid)
            XCTAssertEqual(engine.lastResult.argument, "(6.0-8.0j)")
        }
        XCTAssertEqual(try engine.execute(command: "abs(ans)").scalar, 10)
    }

    @MainActor
    func testFormulasAndFailuresPreserveTheAnswer() throws {
        let engine = newEngine()
        for (source, expected) in [("2π", 2 * Double.pi), ("√(9) + 2**3", 11), ("(2+1)(7-3)", 12),
                                   ("log 100", log(100)), ("log(100,10)", 2), ("-7 % 3", 2),
                                   ("mean -2 0 2", 0), ("sqrt(9)!", 6), ("1_000 × 2 ÷ 4", 500)] {
            XCTAssertEqual(try XCTUnwrap(engine.execute(command: source).scalar), expected, accuracy: 1e-12, source)
        }
        for invalid in ["add 1 nan", "sqrt 1e400", "add 1 2 | divide 0", "mean 5 |", "identity 1000000",
                        "add 1 2 | multiply", "factorial 4.7", "plot_hist 0 2", "eval \"abc", "log 2 1",
                        "lcm 9223372036854775807 2", "prime_count 10000000000", "solve_ode 1 2 3 4 0"] {
            XCTAssertThrowsError(try engine.execute(command: invalid), invalid)
            XCTAssertEqual(engine.lastResult.description, "500")
        }
        XCTAssertEqual(try engine.execute(command: "series 1 5 1 | rolling_mean 3 $").description, "[2, 3, 4]")
        XCTAssertEqual(try engine.execute(command: "series 1 5 1 | mean").description, "3")
        XCTAssertEqual(try engine.execute(command: "prime_count 2").description, "1")
        XCTAssertEqual(try engine.execute(command: "rank [[0,1,0],[0,0,1]]").description, "2")
        XCTAssertEqual(try engine.execute(command: "fill_nulls 8 1 0 null 2").description, "[1, 0, 8, 2]")
        XCTAssertEqual(try engine.execute(command: "drop_nulls 1 null 0").description, "[1, 0]")
    }

    @MainActor
    func testCopiedFunctionDefinitionsWorkAsCommands() throws {
        let engine = newEngine()
        let examples: [(String, String, Double)] = [
            ("def baseline = 7", "baseline", 7),
            ("def twice x = multiply $x 2", "twice 9", 18),
            ("def total a b = add $a $b", "total 3 4", 7)
        ]
        for (source, call, result) in examples {
            let function = try CommandText.definition(source)
            XCTAssertEqual(function.definitionCommand, source)
            _ = try engine.execute(command: function.definitionCommand)
            XCTAssertEqual(try engine.execute(command: call).scalar, result)
        }
    }

    @MainActor
    func testScopedFunctionsPreviewsAndReopening() throws {
        let engine = newEngine()
        _ = try engine.execute(command: "x = 17")
        _ = try engine.execute(command: "def triple x = multiply $x 3")
        XCTAssertEqual(try engine.execute(command: "triple(3) + 2").description, "11")
        XCTAssertNil(engine.preview("clear_vars"))
        XCTAssertNil(engine.preview("x = 100"))
        XCTAssertNil(engine.preview("eval 'clear_vars'"))
        XCTAssertEqual(engine.preview("ans + 1")?.description, "12")
        XCTAssertEqual(engine.lastResult.description, "11")
        XCTAssertEqual(try engine.execute(command: "x").description, "17")
        _ = try engine.execute(command: "def again x = again $x")
        XCTAssertThrowsError(try engine.execute(command: "again 1"))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let store = VariableStore(defaults: defaults)
        store.setSession(id)
        store.set(name: "tiny", value: .number(6.62607015e-34))
        store.set(name: "pair", value: .complex(real: 2, imaginary: -3))
        store.set(name: "ans", value: .matrix([[2, 0], [0, 2]]))
        let reopened = VariableStore(defaults: defaults)
        reopened.setSession(id)
        XCTAssertEqual(reopened.get(name: "tiny")?.scalar, 6.62607015e-34)
        XCTAssertEqual(reopened.get(name: "pair")?.description, "2 − 3i")
        XCTAssertEqual(try OperationExecutor(variableStore: reopened).execute(command: "det $").description, "4")
        reopened.clearAll()
        reopened.setSession(UUID())
        reopened.setSession(id)
        XCTAssertTrue(reopened.getAllVariables().isEmpty)
    }
}
