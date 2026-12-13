import XCTest
@testable import MathCLI

@MainActor
final class CommandCatalogTests: XCTestCase {
    func testChartInspectionAndCSVUseTheSavedSamples() throws {
        let engine = OperationExecutor()
        func graph(_ command: String) throws -> PlotSnapshot {
            guard case .plot(let result) = try engine.execute(command: command) else {
                throw OperationError.executionError(command)
            }
            return result
        }
        let line = try graph("plot sin -6 6")
        let center = try XCTUnwrap(line.nearestIndex(x: 0.01, row: nil))
        XCTAssertEqual(line.points[center].y, 0, accuracy: 1e-12)
        let next = line.points[center + 1]
        XCTAssertEqual(next.x, 0.05)
        XCTAssertEqual(line.caption(next), "x  0.05     y  0.0499791693")
        XCTAssertEqual(line.caption(next, places: 3), "x  0.05     y  0.05")
        XCTAssertTrue(line.caption(next, places: nil).contains(String(next.y)))
        XCTAssertTrue(line.samplesCSV.contains("0.05,\(next.y),0"))
        XCTAssertEqual(line.samplesCSV.split(whereSeparator: \.isNewline).count, 242)
        let heat = try graph("plot_heatmap [[1,2],[3,4]]")
        let i = try XCTUnwrap(heat.nearestIndex(x: 0.1, row: -0.9))
        XCTAssertEqual(heat.points[i].value, 3)
        XCTAssertTrue(heat.samplesCSV.contains("2.0,1.0,3.0\r\n"))
        let histogram = try graph("plot_hist 2 0 1 2 3 4")
        XCTAssertEqual(histogram.samplesCSV, "lower,upper,count\r\n0.0,2.0,2.0\r\n2.0,4.0,3.0\r\n")
        XCTAssertTrue(histogram.caption(histogram.points[1]).contains("]"))
        let scatter = try graph("plot_scatter [1,2,2,3] [100,150,900,950]")
        XCTAssertEqual(scatter.nearestIndex(x: 2, row: 940), 2)
        let box = try graph("plot_box 1 2 3 4 5")
        XCTAssertEqual(box.nearestIndex(x: 3.1, row: nil), 2)
        XCTAssertTrue(box.samplesCSV.contains("median,3.0"))
    }

    func testSearchRanksCommandsAndFindsEverydayNames() {
        let catalog = OperationRegistry.shared
        XCTAssertEqual(catalog.searchOperations(query: " MUL ").first?.0, "multiply")
        XCTAssertEqual(catalog.searchOperations(query: "circle area").first?.0, "area_circle")
        XCTAssertEqual(catalog.searchOperations(query: "area circle").first?.0, "area_circle")
        XCTAssertEqual(catalog.libraryMatches(" √ ").first?.name, "sqrt")
        XCTAssertEqual(catalog.libraryMatches("average").first?.name, "mean")
        XCTAssertEqual(catalog.libraryMatches("Temperature").count, 6)
        XCTAssertTrue(catalog.libraryMatches("unit conversion").contains { $0.name == "feet_to_meters" })
        XCTAssertTrue(catalog.libraryMatches("a made up formula").isEmpty)
        XCTAssertNil(catalog.getOperation(name: "average"))
    }

    func testEveryPublishedCommandHasAWiredExample() throws {
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        let priorTax = VariableStore.shared.sharedValues["tax"]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            TableLibrary.shared.removeSession(id)
            VariableStore.shared.removeSession(id)
            // This suite executes the catalog's "persist tax" example.
            // Do not carry that example into a later notebook test.
            if let priorTax { VariableStore.shared.set(name: "tax", value: priorTax, persist: true) }
            else { VariableStore.shared.unset(name: "tax") }
            FunctionRegistry.shared.removeSession(id)
        }
        let csv = "city,day,units,cost\nA,Mon,2,5\nB,Tue,4,8\nA,Tue,6,13\nB,Mon,8,16\n"
        try csv.write(to: folder.appendingPathComponent("measures.csv"), atomically: true, encoding: .utf8)
        try "price = 20\nprice * 1.08\n".write(to: folder.appendingPathComponent("budget.mathcli"), atomically: true, encoding: .utf8)
        let engine = OperationExecutor()
        let catalog = OperationRegistry.shared
        XCTAssertEqual(catalog.count, 307)
        XCTAssertEqual(Set(catalog.references.keys), Set(catalog.getAllOperationNames()))
        func run(_ example: String) throws -> OperationResult {
            let files = ["measures.csv", "results.csv", "variables.json", "functions.json", "session.json", "budget.mathcli"]
            let source = files.reduce(example) { text, name in
                text.replacingOccurrences(of: name, with: "\"\(folder.appendingPathComponent(name).path)\"")
            }
            return try engine.execute(command: source)
        }
        _ = try run("load_data measures.csv")
        for name in catalog.references.keys.sorted() {
            let example = try XCTUnwrap(catalog.references[name]).example
            do {
                if ["vars", "get", "unset"].contains(name) { _ = try run("radius = 12") }
                if ["funcs", "undef"].contains(name) { _ = try run("def double x = multiply $x 2") }
                if name.hasPrefix("import_") {
                    _ = try run(example.replacingOccurrences(of: "import_", with: "export_"))
                }
                let result = try run(example)
                if case .void = result { XCTFail("No result for \(example)") }
                _ = try result.checked()
                if name.hasPrefix("plot") {
                    guard case .plot(let graph) = result else { XCTFail("No plot for \(example)"); continue }
                    XCTAssertTrue(graph.valid, example)
                }
            } catch {
                XCTFail("\(example) failed with \(error.localizedDescription)")
            }
        }
    }

    func testAlgebraAndPlotBoundaries() throws {
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        defer {
            VariableStore.shared.removeSession(id)
            FunctionRegistry.shared.removeSession(id)
        }
        let engine = OperationExecutor()
        func run(_ source: String) throws -> OperationResult { try engine.execute(command: source) }
        XCTAssertEqual(try run("simplify '(x^2-1)/(x-1)'").argument, "x + 1")
        XCTAssertEqual(try run("factor 'x^2-9'").argument, "(x - 3)*(x + 3)")
        XCTAssertEqual(try run("expand '(x+2)^3'").argument, "x**3 + 6*x**2 + 12*x + 8")
        XCTAssertEqual(try XCTUnwrap(run("limit 'sin(x)/x' x 0").scalar), 1, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(run("integrate 'x^2' 0 3").scalar), 9, accuracy: 1e-9)
        guard case .plot(let graph) = try run("plot '1/x' -2 2") else { return XCTFail("Missing plot") }
        XCTAssertEqual(Set(graph.points.map(\.segment)).count, 2)
        XCTAssertFalse(graph.points.contains { $0.x == 0 })
        for formula in ["1/(x - 0.11)", "tan(x)"] {
            guard case .plot(let sampled) = try run("plot '\(formula)' -2 2") else { return XCTFail("Missing plot") }
            XCTAssertGreaterThan(Set(sampled.points.map(\.segment)).count, 1)
        }
        XCTAssertEqual(engine.lastResult.scalar, 9)
        XCTAssertThrowsError(try run("plot sin 3 1"))
        XCTAssertThrowsError(try run("plot sqrt -3 -1"))
        XCTAssertThrowsError(try run("plot_hist 0 1 2 3"))
        XCTAssertThrowsError(try run("plot_heatmap [[1,2],[3]]"))
    }

    func testPlotFitAndBinEdgesDescribeTheActualData() throws {
        let engine = OperationExecutor()
        guard case .plot(let points) = try engine.execute(command: "plot_scatter [1,2,3,4] [5,7,9,11]"),
              case .plot(let bars) = try engine.execute(command: "plot_hist 2 0 1 2 3 4"),
              case .plot(let unfitted) = try engine.execute(command: "plot_data 5 7 9 11") else {
            return XCTFail("Expected graphs")
        }
        let fit = try XCTUnwrap(points.fit)
        XCTAssertEqual(fit.slope, 2, accuracy: 1e-10)
        XCTAssertEqual(fit.intercept, 3, accuracy: 1e-10)
        XCTAssertEqual(fit.rSquared, 1, accuracy: 1e-10)
        XCTAssertNil(unfitted.fit)
        XCTAssertEqual(bars.binWidth, 2)
        XCTAssertEqual(bars.points.map(\.x), [1, 3])
        XCTAssertEqual(bars.points.map(\.y), [2, 3])
        XCTAssertThrowsError(try engine.execute(command: "plot_scatter [1,1] [2,3]"))
        XCTAssertThrowsError(try engine.execute(command: "plot_heatmap [[1,2]] 42"))
    }

    func testTableRanksIgnoreMissingPairsAndHandleTies() throws {
        let csv = "x,y,category\n1,9,A\n2,2,A\n2,2,A\n4,3,B\n5,1,C\n,4,A\n"
        let frame = try DataFrame.read(Data(csv.utf8), format: "csv")
        for (method, expected) in [("pearson", -0.6447308071870508), ("spearman", -0.6842105263157895),
                                   ("kendall", -0.5555555555555556)] {
            let result = try frame.correlations(method: method)
            XCTAssertEqual(result.columns, ["Column", "x", "y"])
            let value = try XCTUnwrap(result.data[0][2].flatMap(Double.init))
            XCTAssertEqual(value, expected, accuracy: 1e-10)
            XCTAssertEqual(result.data[0][2], result.data[1][1])
        }
        XCTAssertThrowsError(try frame.correlations(method: "unknown"))
        let id = UUID()
        VariableStore.shared.setSession(id)
        defer {
            TableLibrary.shared.removeSession(id)
            VariableStore.shared.removeSession(id)
        }
        try TableLibrary.shared.store(frame, as: "items")
        let engine = OperationExecutor()
        _ = try engine.execute(command: "tax = 42")
        guard case .dataFrame(let added) = try engine.execute(command: "add_column items tax 5") else {
            return XCTFail("No table")
        }
        XCTAssertEqual(added.columns.last, "tax")
        XCTAssertEqual(added.data[0].last ?? nil, "5")
    }

    func testCSVQuotingMissingCellsAndIsolation() throws {
        let csv = "city,note,units\r\n\"Chicago, IL\",\"A \"\"quoted\"\" row\",4\r\nParis,\"two\nlines\",\r\n"
        let frame = try DataFrame.read(Data(csv.utf8), format: "csv")
        XCTAssertEqual(frame.data.count, 2)
        XCTAssertEqual(frame.data.first?[0], "Chicago, IL")
        XCTAssertEqual(frame.data.first?[1], "A \"quoted\" row")
        XCTAssertEqual(frame.data.last?[1], "two\nlines")
        XCTAssertNil(frame.data.last?[2])
        let saved = try frame.write(format: "csv")
        XCTAssertEqual(try DataFrame.read(saved, format: "csv").data, frame.data)
        let first = UUID(), second = UUID()
        VariableStore.shared.setSession(first)
        try TableLibrary.shared.store(frame, as: "cities")
        VariableStore.shared.setSession(second)
        XCTAssertNil(TableLibrary.shared.table(named: "cities"))
        VariableStore.shared.setSession(first)
        XCTAssertEqual(TableLibrary.shared.table(named: "cities")?.data.count, 2)
        TableLibrary.shared.removeSession(first)
        VariableStore.shared.removeSession(first)
    }
}
