import XCTest
@testable import MathCLI

@MainActor
final class GraphTests: XCTestCase {
    private func curve(_ text: String) throws -> GraphCurve {
        try GraphCurve(CurveSpec(expression: text))
    }

    func testCompilationUsesTheNotebookWithoutExecutingCommands() throws {
        let defaults = UserDefaults(suiteName: "MathCLI.graph." + UUID().uuidString)!
        let variables = VariableStore(defaults: defaults)
        let functions = FunctionRegistry(defaults: defaults)
        let session = UUID()
        variables.setSession(session)
        functions.setSession(session)
        defer { variables.removeSession(session); functions.removeSession(session) }
        let engine = OperationExecutor(variableStore: variables, functionRegistry: functions)
        _ = try engine.execute(command: "offset = 4")
        _ = try engine.execute(command: "def scale z = multiply $z 3")
        _ = try engine.execute(command: "def wave n = scale(n)+$offset")
        _ = try engine.execute(command: "42")
        let spec = CurveSpec(expression: "y = wave(x) + 2x + a + b")
        let live = try GraphCurve(spec, a: 2, b: -1, engine: engine, functions: functions)
        XCTAssertEqual(try XCTUnwrap(live.point(3)).y, 20, accuracy: 1e-12)
        XCTAssertEqual(engine.lastResult.scalar, 42)
        XCTAssertNil(variables.get(name: "z"))
        functions.define(name: "loop", parameters: ["x"], body: "loop(x)")
        functions.define(name: "oops", parameters: ["x"], body: "clear_vars")
        for text in ["loop(x)", "oops(x)", "x = 1", "x | multiply 3", "run file", "sin(1,2)", "delete(x)"] {
            XCTAssertThrowsError(try GraphCurve(CurveSpec(expression: text), engine: engine, functions: functions), text)
        }
        XCTAssertEqual(variables.get(name: "offset")?.scalar, 4)
        XCTAssertEqual(engine.lastResult.scalar, 42)
    }

    func testEquationGrammarMatchesTheCalculatorForRealValues() throws {
        let engine = OperationExecutor()
        for text in ["2x^2-3x+4", "sin(x) + cos(2*x)", "log(x, 10)", "ln(x)+log10(x)",
                     "sqrt(x) + cbrt(-x)", "abs(x-2)", "x^3 % 4", "exp(-x)", "asin(tanh(x))",
                     "atan2(x,-2)", "to_degrees(x)", "floor(x) + ceil(x)", "pi*x/2", "5!/(1+x)"] {
            let graph = try curve(text)
            let parsed = try Formula.parse(text)
            for x in [0.01, 0.5, 1.0, 1.5, 2.0, 3.75] {
                let expected = try engine.numeric(parsed, bindings: ["x": x])
                XCTAssertEqual(try XCTUnwrap(graph.point(x), text).y, expected, accuracy: 1e-10, text)
            }
        }
        let absolute = try curve("x(x+1)")
        XCTAssertEqual(try XCTUnwrap(absolute.point(2)).y, 6, accuracy: 1e-12)
    }

    func testCartesianPolarAndParametricCurves() throws {
        let rose = try GraphCurve(CurveSpec(expression: "2*cos(3θ)", mode: .polar))
        XCTAssertEqual(try XCTUnwrap(rose.point(0)).x, 2, accuracy: 1e-12)
        let circle = try GraphCurve(CurveSpec(expression: "3*cos(t)", mode: .parametric, secondary: "3*sin(t)"))
        let top = try XCTUnwrap(circle.point(Double.pi / 2))
        XCTAssertEqual(top.x, 0, accuracy: 1e-12)
        XCTAssertEqual(top.y, 3, accuracy: 1e-12)
        XCTAssertNil(try curve("sqrt(x)").point(-1))
        XCTAssertNil(try curve("1/x").point(0))
        XCTAssertNil(try curve("exp(x)").point(1000))
    }

    func testNoSegmentsOrRootsCrossAnAsymptote() throws {
        let window = GraphWindow(xMin: -4, xMax: 4, yMin: -5, yMax: 5)
        for text in ["1/x", "1/(x-0.123)", "1/(x-0.123)^2"] {
            let graph = try curve(text)
            let samples = graph.samples(in: window, count: 357)
            let pole = text == "1/x" ? 0 : 0.123
            XCTAssertGreaterThan(samples.count, 60)
            for (p, q) in zip(samples, samples.dropFirst()) where p.x < pole && q.x > pole {
                XCTAssertNotEqual(p.segment, q.segment, text)
            }
            XCTAssertTrue(graph.roots(in: window).isEmpty, text)
        }
        let tangent = try curve("tan(x)")
        let roots = tangent.roots(in: window)
        XCTAssertEqual(roots.count, 3)
        for (point, x) in zip(roots, [-Double.pi, 0, Double.pi]) {
            XCTAssertEqual(point.x, x, accuracy: 1e-8)
        }
    }

    func testIntersectionsRepeatedRootsExtremaSlopeAndArea() throws {
        let window = GraphWindow(xMin: -4, xMax: 4, yMin: -5, yMax: 5)
        let parabola = try curve("x^2-1")
        let line = try curve("2x-1")
        let points = parabola.roots(in: window, other: line)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(try XCTUnwrap(points.first).x, 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(points.last).x, 2, accuracy: 1e-9)
        let touching = try curve("(x-0.12345)^2")
        XCTAssertEqual(try XCTUnwrap(touching.roots(in: window).first).x, 0.12345, accuracy: 1e-7)
        XCTAssertTrue(try curve("0").roots(in: window).isEmpty)
        XCTAssertTrue(parabola.roots(in: window, other: parabola).isEmpty)
        XCTAssertEqual(try XCTUnwrap(parabola.extrema(in: window).first).point.y, -1, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(parabola.slope(at: -3)), -6, accuracy: 1e-7)
        XCTAssertNil(try curve("abs(x)").slope(at: 0))
        XCTAssertEqual(try XCTUnwrap(try curve("sin(x)").integral(0, Double.pi)), 2, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(parabola.integral(2, 0)), -2.0/3, accuracy: 1e-8)
        XCTAssertNil(try curve("1/(x-0.123)").integral(-1, 1))
        XCTAssertNil(try curve("sqrt(x)").integral(-1, 1))
    }

    func testAnalysisAcrossScalesAndRepeatedPeriods() throws {
        let window = GraphWindow.initial
        XCTAssertTrue(try curve("1e-16*(x^2+1)").roots(in: window).isEmpty)
        XCTAssertTrue(try curve("x^2+1e-16").roots(in: window).isEmpty)
        let tiny = try curve("1e-16*(x-0.12345)^2")
        XCTAssertEqual(try XCTUnwrap(tiny.roots(in: window).first).x, 0.12345, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(try curve("1e11+x").slope(at: 0)), 1, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(try curve("1e8*x^2").slope(at: 0)), 0, accuracy: 1e-7)
        XCTAssertNil(try curve("abs(x)").slope(at: 0))
        XCTAssertEqual(try XCTUnwrap(try curve("sin(68*pi*x)^2").integral(0, 1)), 0.5, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(try curve("cos(136*pi*x)").integral(0, 1)), 0, accuracy: 1e-8)
    }

    func testTrigonometricWindowFindsZerosOnSamplingLinesAndBoundaries() throws {
        let pi = Double.pi
        let window = GraphWindow(xMin: -2 * pi, xMax: 2 * pi, yMin: -2, yMax: 2)
        for (source, expected) in [("sin(x)", [-2*pi, -pi, 0, pi, 2*pi]),
                                   ("tan(x)", [-2*pi, -pi, 0, pi, 2*pi]),
                                   ("sin(x)^2", [-2*pi, -pi, 0, pi, 2*pi]),
                                   ("cos(x)", [-1.5*pi, -0.5*pi, 0.5*pi, 1.5*pi]),
                                   ("(x-pi/2)^2", [pi/2])] {
            let roots = try curve(source).roots(in: window)
            XCTAssertEqual(roots.count, expected.count, source)
            for (point, x) in zip(roots, expected) { XCTAssertEqual(point.x, x, accuracy: 1e-10, source) }
        }
        let shifted = try curve("sin(x)-0.5")
        XCTAssertEqual(shifted.roots(in: window).count, 4)
        let half = try curve("0.5")
        XCTAssertEqual(try curve("sin(x)").roots(in: window, other: half).count, 4)
        for source in ["(x-0.12345)^2+1e-16", "floor(x)-1e-13", "1/(x-pi)", "1e-90*(x^2+1)"] {
            XCTAssertTrue(try curve(source).roots(in: window).isEmpty, source)
        }
    }

    func testStepsDoNotBecomeTurningPointsOrDiagonalStrokes() throws {
        let window = GraphWindow(xMin: -6, xMax: 6, yMin: -20, yMax: 20)
        for formula in ["floor(x)", "ceil(x)", "round(x)", "trunc(x)", "-floor(x)"] {
            let steps = try curve(formula)
            XCTAssertTrue(steps.extrema(in: window).isEmpty, formula)
            let samples = steps.samples(in: window, count: 721)
            let jumps = zip(samples, samples.dropFirst()).filter { $0.y != $1.y }
            XCTAssertGreaterThan(jumps.count, 5)
            XCTAssertTrue(jumps.allSatisfy { $0.segment != $1.segment }, formula)
        }
        let ramp = try curve("mod(x,1)").samples(in: window, count: 721)
        XCTAssertTrue(zip(ramp, ramp.dropFirst()).allSatisfy { $0.y < $1.y || $0.segment != $1.segment })
        let straight = try curve("100x").samples(in: window, count: 721).filter { abs($0.y) < 20 }
        XCTAssertEqual(Set(straight.map(\.segment)).count, 1)
    }

    func testRepeatedWavesCannotMasqueradeAsAFlatLineAtTheScreenResolution() throws {
        let window = GraphWindow.initial
        // One revolution per sample at common phone widths. Just sampling
        // the midpoint also misses the sine wave at this frequency.
        for (source, count) in [("sin(130*pi*x)", 780), ("cos(128*pi*x)", 768),
                                ("sin(256*pi*x)", 1536), ("cos(127.95*pi*x)", 768)] {
            let points = try curve(source).samples(in: window, count: count)
            XCTAssertTrue(points.count <= 4097)
            XCTAssertTrue(points.contains { $0.y < -0.99 }, source)
            XCTAssertTrue(points.contains { $0.y > 0.99 }, source)
            XCTAssertGreaterThan(zip(points, points.dropFirst()).filter { $0.y < 0 && $1.y >= 0 }.count, 700, source)
            XCTAssertEqual(Set(points.map(\.segment)).count, 1, source)
        }
        let wave = try curve("cos(128*pi*x)")
        XCTAssertGreaterThan(wave.roots(in: window).count, 10)
        XCTAssertGreaterThan(wave.extrema(in: window).count, 10)
        for source in ["sin(x)", "sin(2*x)", "cos(3*x)", "x^2-1", "1/(1+x^2)"] {
            XCTAssertEqual(try curve(source).samples(in: window, count: 780).count, 781, source)
        }
    }

    func testTurnsRequireARealChangeOfDirectionEvenAtSmallScales() throws {
        let window = GraphWindow.initial
        XCTAssertTrue(try curve("sin(x)^2+cos(x)^2").extrema(in: window).isEmpty)
        for (source, x) in [("x^2+1", 0.0), ("abs(x-0.12)", 0.12),
                            ("1e-20*(x-0.1)^2", 0.1), ("(x-0.0078125)^2", 0.0078125)] {
            let turns = try curve(source).extrema(in: window)
            XCTAssertEqual(turns.count, 1, source)
            let minimum = try XCTUnwrap(turns.first)
            XCTAssertTrue(minimum.minimum, source)
            XCTAssertEqual(minimum.point.x, x, accuracy: 1e-9, source)
        }
        let wave = try curve("cos(x)").extrema(in: window)
        XCTAssertEqual(wave.map(\.minimum), [true, false, true])
    }

    func testSignedAreaAtACornerAndVerticalTangent() throws {
        XCTAssertEqual(try XCTUnwrap(try curve("sqrt(x)").integral(0, 1)), 2.0/3, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try curve("sqrt(1-x^2)").integral(-1, 1)), Double.pi/2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try curve("cbrt(x)").integral(1, 0)), -0.75, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try curve("abs(x-1/3)").integral(0, 1)), 5.0/18, accuracy: 1e-9)
        // The corner lies between a panel endpoint and the first open quadrature node.
        let corner = try curve("abs(x-2.498614)")
        XCTAssertEqual(try XCTUnwrap(corner.integral(-5, 5)), 25 + 2.498614 * 2.498614, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try curve("floor(x)").integral(0, 2)), 1, accuracy: 1e-9)
        XCTAssertNil(try curve("1/(x-1/3)").integral(0, 1))
        XCTAssertNil(try curve("tan(x)").integral(0, Double.pi))
    }

    func testBoundsRejectInvalidNumbersAndPinchKeepsItsAnchor() throws {
        let original = GraphWindow(xMin: -4, xMax: 4, yMin: -2, yMax: 6)
        let zoomed = original.zoom(by: 2, anchorX: 0.25, anchorY: 0.75)
        XCTAssertEqual(zoomed.xMin, -3, accuracy: 1e-12)
        XCTAssertEqual(zoomed.yMax, 3, accuracy: 1e-12)
        XCTAssertEqual(zoomed.width, 4)
        XCTAssertEqual(zoomed.height, 4)
        XCTAssertEqual(original.zoom(by: .nan), original)
        XCTAssertFalse(GraphWindow(xMin: 1, xMax: 1, yMin: 0, yMax: 1).valid)
        XCTAssertFalse(GraphWindow(xMin: -1, xMax: 1, yMin: -.infinity, yMax: 1).valid)
        for scale in [1e-5, 1.0, 1e5] {
            let ticks = GraphWindow.ticks(from: -scale, to: scale, target: 5)
            XCTAssertTrue(ticks.contains(0))
            XCTAssertTrue((3...10).contains(ticks.count))
        }
    }

    func testEqualAxesStayRoundAcrossFoldAndRotationWithoutZoomDrift() throws {
        var draft = GraphDraft()
        let box = GraphWindow(xMin: -2, xMax: 6, yMin: -5, yMax: 3)
        draft.applyBounds(box, aspect: 1)
        draft = try XCTUnwrap(GraphDraft.decode(try JSONEncoder().encode(draft)))
        for aspect in [0.55, 0.82, 2.2, 1.08, 0.6, 1] {
            draft.resizeCanvas(aspect: aspect)
            let w = draft.window
            XCTAssertEqual(w.width / w.height, aspect, accuracy: 1e-12)
            XCTAssertEqual((w.xMin + w.xMax)/2, 2, accuracy: 1e-10)
            XCTAssertEqual((w.yMin + w.yMax)/2, -1, accuracy: 1e-10)
            XCTAssertEqual(min(w.width, w.height), 8, accuracy: 1e-10)
        }
        draft.applyBounds(.initial, aspect: 1)
        draft.resizeCanvas(aspect: 2.5)
        XCTAssertEqual(draft.window, .initial)
    }

    func testSavedGraphSurvivesExpiryWithFreeCurvesStillEditable() throws {
        var draft = GraphDraft()
        let second = CurveSpec(expression: "x^2-1", color: 1)
        let third = CurveSpec(expression: "3*cos(2θ)", mode: .polar, color: 2)
        XCTAssertTrue(draft.upsert(second, pro: false))
        XCTAssertFalse(draft.upsert(third, pro: false))
        XCTAssertTrue(draft.upsert(third, pro: true))
        draft.window = .initial.zoom(by: 3)
        let data = try JSONEncoder().encode(draft)
        let reopened = try XCTUnwrap(GraphDraft.decode(data))
        XCTAssertEqual(reopened, draft)
        XCTAssertTrue(reopened.allows(second, pro: false))
        XCTAssertFalse(reopened.allows(third, pro: false))
        XCTAssertTrue(reopened.allows(third, pro: true))
        XCTAssertEqual(reopened.curves.count, 3)
        draft.curves.append(second)
        XCTAssertNil(GraphDraft.decode(try JSONEncoder().encode(draft)))
    }

    func testTableAndPlotSnapshotsKeepRealGapsAndExcludeUserTextFromCSV() throws {
        let graph = try curve("1/x")
        let samples = graph.samples(in: .initial, count: 240)
        let plot = try XCTUnwrap(graph.snapshot(samples))
        XCTAssertTrue(plot.valid)
        XCTAssertTrue(Set(plot.points.map(\.segment)).count > 1)
        let rows = graph.table(start: -1, step: 1, count: 3)
        XCTAssertEqual(rows.count, 3)
        XCTAssertNil(rows[1].point)
        let csv = GraphRow.csv(rows)
        XCTAssertEqual(csv, "parameter,x,y\r\n-1.0,-1.0,-1.0\r\n0.0,,\r\n1.0,1.0,1.0\r\n")
        XCTAssertTrue(graph.table(start: 1, step: 0, count: 10).isEmpty)
    }
}
