import XCTest
@testable import MathCLI

@MainActor
final class CommandCatalogTests: XCTestCase {
    func testEveryPublishedCommandHasAWiredExample() throws {
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            TableLibrary.shared.removeSession(id)
            VariableStore.shared.removeSession(id)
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
        XCTAssertEqual(engine.lastResult.scalar, 9)
        XCTAssertThrowsError(try run("plot sin 3 1"))
        XCTAssertThrowsError(try run("plot sqrt -3 -1"))
        XCTAssertThrowsError(try run("plot_hist 0 1 2 3"))
        XCTAssertThrowsError(try run("plot_heatmap [[1,2],[3]]"))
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
