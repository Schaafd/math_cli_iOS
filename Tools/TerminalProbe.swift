// Standalone probe for check_exchange.py. Compiles the production iPhone
// parser and file codec on a Mac without the SwiftUI app or Python bindings.
import Foundation

@main
struct TerminalProbe {
    static func main() throws {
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
        guard engine.lastResult.scalar == 9, loaded?.name == "Bridge", loaded?.history?.count == 5 else {
            throw OperationError.importError("Session metadata or answer changed on the way to the phone")
        }
        let additions: [(String, Double?)] = [("ans + 1", 10), ("matrix 2 2 1 2 3 4 | set m", nil), ("double $radius", 24)]
        for (command, expected) in additions {
            let result = try engine.execute(command: command)
            guard result.scalar == expected else { throw OperationError.executionError(command) }
            loaded?.history?.append(TerminalDocument.Line(command: command, value: result, timestamp: Date()))
        }
        _ = try engine.execute(command: "export_session \"\(address.appendingPathComponent("phone.json").path)\"")
    }
}
