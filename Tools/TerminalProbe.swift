// Standalone probe for check_exchange.py. Compiles the production iPhone
// parser and file codec on a Mac without the SwiftUI app or Python bindings.
import Foundation

@main
struct TerminalProbe {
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

    static func main() throws {
        defer { WorkspaceDefaults.discardProbe() }
        if CommandLine.arguments[1] == "--timing" { return try measureNotebook() }
        if CommandLine.arguments[1] == "--batch" { return try runBatch() }
        let address = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let id = UUID()
        VariableStore.shared.setSession(id)
        FunctionRegistry.shared.setSession(id)
        defer {
            VariableStore.shared.removeSession(id)
            FunctionRegistry.shared.removeSession(id)
        }
        let engine = OperationExecutor()
        var loaded: TerminalDocument?
        engine.importNotebook = { document in
            loaded = document
            VariableStore.shared.replace(document.values, for: id)
            FunctionRegistry.shared.replace(document.definitions, for: id)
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
        _ = try engine.execute(command: "export_session \"\(address.appendingPathComponent("phone.json").path)\"")
    }
}
