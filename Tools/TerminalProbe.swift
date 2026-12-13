// Standalone probe for check_exchange.py. Compiles the production iPhone
// parser and file codec on a Mac without the SwiftUI app or Python bindings.
import Foundation

@main
struct TerminalProbe {
    /// Exercise the same records as SwiftData without linking the iOS UI.
    private final class Notebook: NotebookMemory {
        let id = UUID()
        var namedValuesData: Data?
        var answerData: Data?
        var definitionsData: Data?
        var recoveryData: Data?
    }

    private struct Answer: Encodable {
        var value: OperationResult?
        var error: String?
    }

    private static func runBatch() throws {
        let commands = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        let engine = OperationExecutor()
        let answers = commands.map { input -> Answer in
            do { return Answer(value: try engine.execute(command: input)) }
            catch { return Answer(error: error.localizedDescription) }
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(answers))
    }

    /// Report relative storage costs without a wall-clock test threshold.
    /// Always verify that reopening recovers both the value and the answer.
    private static func measureNotebook() throws {
        let id = UUID()
        let suite = "MathCLI.Probe." + id.uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw OperationError.executionError("Test preferences unavailable") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VariableStore(defaults: defaults)
        store.setSession(id)
        let engine = OperationExecutor(variableStore: store)
        _ = try engine.execute(command: "1+1")
        for size in [0, 256] {
            let row = (0..<size).map { sin(Double($0)) }
            let matrix = Array(repeating: row, count: size)
            if size > 0 { store.set(name: "large", value: .matrix(matrix)) }
            let clock = ContinuousClock()
            let elapsed = try clock.measure {
                for _ in 0..<50 { _ = try engine.execute(command: "ans + 1") }
            }
            let restored = VariableStore(defaults: defaults).values(for: id)
            guard restored["ans"]?.scalar == (size == 0 ? 52 : 102) else {
                throw OperationError.executionError("The previous answer changed on reopening")
            }
            if size > 0 {
                guard case .matrix(let copy) = restored["large"], copy == matrix else {
                    throw OperationError.executionError("An unrelated calculation changed the saved matrix")
                }
            }
            print("50 saved answers with \(size) × \(size) stored matrix in \(elapsed)")
        }
    }

    /// Measure expression evaluation without chart rendering, UI or disk
    /// storage. Validate the samples independently of the observed time.
    private static func measurePlot() throws {
        let engine = OperationExecutor()
        let formula = try Formula.parse("sin(x)^2 + cos(x)^2 + sin(x/2) * x")
        var checksum = 0.0
        let elapsed = try ContinuousClock().measure {
            for shift in 0..<10 {
                for i in -120...120 {
                    let x = Double(i + shift) / 20
                    checksum += try engine.numeric(formula, bindings: ["x": x])
                }
            }
        }
        var expected = 0.0
        for shift in 0..<10 {
            for i in -120...120 {
                let x = Double(i + shift) / 20
                expected += 1 + sin(x / 2) * x
            }
        }
        guard abs(checksum - expected) < 1e-8 else { throw OperationError.executionError("Incorrect plot samples") }
        print("2,410 evaluations of the sampled formula in \(elapsed)")
    }

    private static func sync(_ folder: URL) throws {
        let files = DriveFiles(folder: folder)
        let copies = try files.read()
        guard copies.count == 1, let source = copies.values.first?.values.first else {
            throw NotebookReplica.Problem.invalid
        }
        var packet = source
        packet.writer = UUID().syncID
        for other in copies.values.first?.values ?? [:].values { try packet.merge(other) }
        var ids = packet.rowIDs
        var document = try packet.document(ids: ids)
        let initial = try packet.projection(document, ids: ids)
        let base = NotebookReplica.State(packet: packet, projection: initial)
        try packet.edit(initial, since: base.seen)
        guard packet == base.packet, document.values["ans"]?.scalar == 24,
              document.definitions["double"] != nil, document.history?.count == 3 else {
            throw NotebookReplica.Problem.invalid
        }
        let notebook = Notebook()
        try notebook.prepareMemory(values: document.values, definitions: document.definitions)
        VariableStore.shared.setSession(notebook.id, memory: notebook)
        FunctionRegistry.shared.setSession(notebook.id, memory: notebook)
        let answer = try OperationExecutor().execute(command: "ans + 1")
        document.values["ans"] = answer
        document.name = "Garden plans"
        document.history?[0].bookmarked = true
        document.history?[0].bookmarkName = "Width"
        document.history?.append(.init(command: "ans + 1", value: answer, timestamp: Date()))
        ids.append(UUID().syncID)
        try packet.edit(packet.projection(document, ids: ids), since: base.seen)
        try files.write([packet])
        let after = try files.read()
        guard after[packet.book]?[packet.writer] == packet else { throw NotebookReplica.Problem.invalid }
    }

    static func main() throws {
        defer { WorkspaceDefaults.discardProbe() }
        if CommandLine.arguments[1] == "--sync" {
            return try sync(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
        }
        if CommandLine.arguments[1] == "--format" {
            let expressions = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
            let formatted = expressions.map { expression in EquationFormat.allCases.map { $0.equation(expression) } }
            try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(formatted))
            return
        }
        if CommandLine.arguments[1] == "--search" {
            let registry = OperationRegistry.shared
            guard registry.references.count == registry.count else {
                throw OperationError.executionError("Missing search catalog")
            }
            let queries = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
            let rankings = queries.map { registry.searchOperations(query: $0).map(\.0) }
            try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(rankings))
            return
        }
        if CommandLine.arguments[1] == "--timing" {
            try measureNotebook()
            try measurePlot()
            return
        }
        if CommandLine.arguments[1] == "--batch" { return try runBatch() }
        let address = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let notebook = Notebook()
        defer {
            VariableStore.shared.removeSession(notebook.id)
            FunctionRegistry.shared.removeSession(notebook.id)
        }
        let engine = OperationExecutor()
        var loaded: TerminalDocument?
        engine.importNotebook = { document in
            loaded = document
            try notebook.prepareMemory(values: document.values, definitions: document.definitions)
            VariableStore.shared.setSession(notebook.id, memory: notebook)
            FunctionRegistry.shared.setSession(notebook.id, memory: notebook)
        }
        engine.sessionForExport = {
            var current = TerminalDocument.current()
            current.name = loaded?.name ?? "Imported"
            current.history = loaded?.history
            return current
        }
        _ = try engine.execute(command: "import_session \"\(address.appendingPathComponent("cli.json").path)\"")
        guard engine.lastResult.scalar == 9, loaded?.name == "Bridge", loaded?.history?.count == 6 else {
            throw OperationError.importError("Session metadata or answer changed on the way to the phone")
        }
        guard case .dataFrame(let cities) = loaded?.values["cities"],
              cities.columns == ["Index", "tag", "active", "n"],
              cities.data[0] == ["A", "001", "true", "2"],
              case .integerMapping(let factors) = loaded?.history?[4].value, factors == [2: 2, 3: 1, 7: 1] else {
            throw OperationError.importError("Indexed table or integer mapping changed")
        }
        let additions: [(String, Double?)] = [
            ("ans + 1", 10), ("matrix 2 2 1 2 3 4 | set m", nil), ("prime_factors 45", nil), ("double $radius", 24)
        ]
        for (command, expected) in additions {
            let result = try engine.execute(command: command)
            guard result.scalar == expected else { throw OperationError.executionError(command) }
            loaded?.history?.append(TerminalDocument.Line(command: command, value: result, timestamp: Date()))
        }
        let reloaded = VariableStore().values(for: notebook.id, memory: notebook)
        let functions = FunctionRegistry().functions(for: notebook.id, memory: notebook)
        guard reloaded["ans"]?.scalar == 24, reloaded["radius"]?.scalar == 12,
              reloaded["m"] != nil, functions["double"] != nil else {
            throw OperationError.executionError("The notebook lost a value when reopened")
        }
        _ = try engine.execute(command: "export_session \"\(address.appendingPathComponent("phone.json").path)\"")
    }
}
