import Foundation

protocol FileOperation: MathOperation {}

extension FileOperation {
    static var category: OperationCategory { .export }
    static func execute(args: [Any]) throws -> OperationResult {
        try TerminalFiles.execute(name, args.map { String(describing: $0) })
    }
}

struct ExportSessionOperation: FileOperation {
    static var name = "export_session"
    static var arguments = ["filepath", "format"]
    static var help = "Export session (vars + funcs): export_session filepath [format]"
}

struct ImportSessionOperation: FileOperation {
    static var name = "import_session"
    static var arguments = ["filepath", "merge"]
    static var help = "Import session: import_session filepath [merge]"
}

struct ExportVarsOperation: FileOperation {
    static var name = "export_vars"
    static var arguments = ["filepath"]
    static var help = "Export variables to JSON: export_vars filepath"
}

struct ImportVarsOperation: FileOperation {
    static var name = "import_vars"
    static var arguments = ["filepath"]
    static var help = "Import variables from JSON: import_vars filepath"
}

struct ExportFuncsOperation: FileOperation {
    static var name = "export_funcs"
    static var arguments = ["filepath"]
    static var help = "Export user functions to JSON: export_funcs filepath"
}

struct ImportFuncsOperation: FileOperation {
    static var name = "import_funcs"
    static var arguments = ["filepath"]
    static var help = "Import user functions from JSON: import_funcs filepath"
}

enum TerminalFiles {
    static func execute(_ name: String, _ args: [String],
                        snapshot: (() -> TerminalDocument)? = nil,
                        restore: ((TerminalDocument) throws -> Void)? = nil) throws -> OperationResult {
        let maximum = name.hasSuffix("_session") ? 2 : 1
        guard let path = args.first, args.count <= maximum else { throw OperationError.invalidArgumentCount(expected: 1, got: args.count) }
        let url = try WorkspaceFiles.resolve(path)
        let vars = VariableStore.shared
        let funcs = FunctionRegistry.shared
        func read() throws -> Data { try WorkspaceFiles.read(url, limit: TerminalDocument.limit) }
        func write(_ data: Data) throws {
            guard data.count <= TerminalDocument.limit else { throw OperationError.invalidValue("Export fewer values") }
            try data.write(to: url, options: .atomic)
        }
        func apply(_ values: [String: OperationResult], _ definitions: [String: UserFunction], merge: Bool = true) {
            vars.batch {
                if !merge { vars.clearSessionVariables(); funcs.clearSessionFunctions() }
                for (key, value) in values { vars.set(name: key, value: value) }
                for fn in definitions.values { funcs.define(name: fn.name, parameters: fn.parameters, body: fn.body, help: fn.help) }
            }
        }

        let label: String
        switch name {
        case "export_vars":
            try write(TerminalDocument.json(vars.getAllVariables().mapValues { try TerminalDocument.object($0) }))
            label = "Variables exported to"
        case "import_vars":
            let values = try TerminalDocument.readVariables(read())
            apply(values, [:])
            label = "Variables imported from"
        case "export_funcs":
            try write(TerminalDocument.json(TerminalDocument.current().functionObject))
            label = "Functions exported to"
        case "import_funcs":
            let functions = try TerminalDocument.readFunctions(read())
            apply([:], functions)
            label = "Functions imported from"
        case "export_session":
            let session = snapshot?() ?? TerminalDocument.current()
            let format = args.count == 2 ? args[1].lowercased() : "json"
            switch format {
            case "json": try write(session.encoded())
            case "md", "markdown", "tex", "latex":
                try write(Data(session.notes(latex: format == "tex" || format == "latex").utf8))
            default: throw OperationError.invalidValue("Choose json, markdown or latex")
            }
            label = "Session exported to"
        case "import_session":
            let input = try TerminalDocument.decode(read())
            let flag = args.count > 1 ? args[1].lowercased() : "true"
            guard let merge = Bool(flag) else { throw OperationError.invalidValue("Merge must be true or false") }
            if input.history != nil, let restore { try restore(input) }
            else { apply(input.values, input.definitions, merge: merge) }
            label = "Session imported from"
        default: throw OperationError.operationNotFound(name)
        }
        return .string("\(label) \(url.lastPathComponent)")
    }
}

extension TerminalDocument {
    func notes(latex: Bool) -> String {
        var lines = [name, ""]
        for key in values.keys.sorted() {
            if let value = values[key] { lines.append("\(key) = \(value.argument)") }
        }
        for key in definitions.keys.sorted() {
            if let fn = definitions[key] {
                lines.append("def \(fn.name) \(fn.parameters.joined(separator: " ")) = \(fn.body)")
            }
        }
        for line in history ?? [] {
            lines.append("\n> \(line.command)")
            lines.append(line.value.description)
        }
        let content = lines.joined(separator: "\n")
        if latex {
            let escaped = content.replacingOccurrences(of: "\\end{verbatim}", with: "\\end {verbatim}")
            return "\\documentclass{article}\n\\begin{document}\n\\begin{verbatim}\n\(escaped)\n\\end{verbatim}\n\\end{document}\n"
        }
        let fence = String(repeating: "\u{60}", count: max(3, (content.split { $0 != "\u{60}" }.map(\.count).max() ?? 0) + 1))
        return "# Math CLI\n\n\(fence)text\n\(content)\n\(fence)\n"
    }
}
