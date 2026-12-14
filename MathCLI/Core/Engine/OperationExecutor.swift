import Foundation

/// Tokenize only calculator syntax. Quotes, escaped separators and array
/// boundaries must survive the pipeline split before arguments are decoded.
enum CommandText {
    static func split(_ text: String, separator: Character? = nil) throws -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var escaped = false
        var brackets = 0
        var started = false
        func finish() {
            if separator == nil {
                if started { words.append(word) }
            } else { words.append(word.trimmingCharacters(in: .whitespacesAndNewlines)) }
            word = ""
            started = false
        }
        for char in text {
            if escaped {
                word.append(char)
                escaped = false
            } else if char == "\\" && quote != "'" {
                if separator != nil { word.append(char) }
                escaped = true
                started = true
            } else if let opening = quote {
                if char == opening { quote = nil }
                if separator != nil || char != opening { word.append(char) }
            } else if char == "'" || char == "\"" {
                quote = char
                started = true
                if separator != nil { word.append(char) }
            } else if brackets == 0 && (separator.map { $0 == char } ?? char.isWhitespace) {
                finish()
            } else {
                if char == "[" { brackets += 1 }
                if char == "]" { brackets -= 1 }
                guard (0...8).contains(brackets) else { throw OperationError.parsingError("Check the array brackets") }
                word.append(char)
                started = true
            }
        }
        guard quote == nil, !escaped, brackets == 0 else {
            throw OperationError.parsingError("Close the quote, escape or array before continuing")
        }
        finish()
        return words
    }

    static func valid(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_", name.count <= 80 else { return false }
        return name.lowercased() != "ans" && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    static func definition(_ source: String) throws -> UserFunction {
        let pair = try split(source, separator: "=")
        let name: String
        let parameters: [String]
        let body: String
        if pair.count >= 2 {
            let header = try split(pair[0])
            guard header.count >= 2 else { throw OperationError.invalidValue("Use def double x = 2*x") }
            name = header[1]
            parameters = Array(header.dropFirst(2))
            body = pair.dropFirst().joined(separator: "=")
        } else {
            let words = try split(source)
            guard words.count >= 4, let last = words.last else { throw OperationError.invalidValue("Use def double x = 2*x") }
            name = words[1]
            parameters = Array(words.dropFirst(2).dropLast())
            body = last
        }
        let fn = UserFunction(name: name, parameters: parameters, body: body)
        try validate(fn)
        return fn
    }

    static func validate(_ fn: UserFunction) throws {
        guard valid(fn.name), fn.parameters.allSatisfy({ valid($0) }), Set(fn.parameters).count == fn.parameters.count,
              fn.parameters.count <= 32, !fn.body.isEmpty, fn.body.utf8.count <= 8192 else {
            throw OperationError.invalidValue("Use a name, distinct parameters and a formula. Try def double x = 2*x")
        }
    }
}

final class OperationExecutor {
    private let registry: OperationRegistry
    private let variableStore: VariableStore
    private let functionRegistry: FunctionRegistry
    private var depth = 0
    private var remainingCalls = 0
    private var scriptFiles: [URL] = []
    var sessionForExport: (() -> TerminalDocument)?
    var importNotebook: ((TerminalDocument) throws -> Void)?

    var lastResult: OperationResult { variableStore.get(name: "ans") ?? .void }

    init(registry: OperationRegistry = .shared,
         variableStore: VariableStore = .shared,
         functionRegistry: FunctionRegistry = .shared) {
        self.registry = registry
        self.variableStore = variableStore
        self.functionRegistry = functionRegistry
    }

    func execute(command: String) throws -> OperationResult {
        remainingCalls = 1024
        return try variableStore.batch {
            try evaluate(command, previous: variableStore.get(name: "ans"), mode: .commit)
        }
    }

    struct PreviewStep {
        let command: String
        let result: OperationResult
    }

    /// Only pure calculations can run while typing. Collect intermediate
    /// answers during the same pass, without executing each prefix again.
    func previewSteps(_ command: String) -> [PreviewStep] {
        guard command.utf8.count <= 256, !command.contains("=") else { return [] }
        remainingCalls = 32
        var steps = [PreviewStep]()
        let result = try? evaluate(command, previous: variableStore.get(name: "ans"), mode: .preview) {
            steps.append($0)
        }
        guard result?.isNumericAnswer == true else { return [] }
        return steps
    }

    func preview(_ command: String) -> OperationResult? {
        previewSteps(command).last?.result
    }

    private enum Mode { case commit, function, preview }

    private func evaluate(_ command: String, previous: OperationResult?, mode: Mode,
                          recording: ((PreviewStep) -> Void)? = nil) throws -> OperationResult {
        guard command.utf8.count <= 65536, depth < 12, remainingCalls > 0 else {
            throw OperationError.invalidValue("Calculation exceeds the nesting or length limit")
        }
        depth += 1
        remainingCalls -= 1
        defer { depth -= 1 }

        var text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .void }
        if text.hasPrefix("chain ") { text = String(text.dropFirst(6)) }
        let first = text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        if first == "def" {
            guard mode == .commit else { throw OperationError.invalidValue("Define a function outside the expression") }
            let fn = try CommandText.definition(text)
            guard registry.getOperation(name: fn.name) == nil else {
                throw OperationError.invalidValue("That name is already a calculator command")
            }
            functionRegistry.define(name: fn.name, parameters: fn.parameters, body: fn.body)
            return .string("\(fn.name)(\(fn.parameters.joined(separator: ", "))) = \(fn.body)")
        }
        let parts = try CommandText.split(text, separator: "|")
        guard parts.count <= 64, !parts.contains("") else {
            throw OperationError.parsingError("Enter a calculation on both sides of each pipe")
        }

        var current = previous
        for (index, part) in parts.enumerated() {
            let next = try step(part, previous: current, piped: index > 0, mode: mode).checked()
            recording?(PreviewStep(command: part, result: next))
            current = next
        }
        let value = current ?? .void
        guard mode == .commit else { return value }
        let administrative: Set<String> = [
            "def", "funcs", "vars", "undef", "unset", "clear_vars", "import_vars", "import_funcs",
            "import_session", "export_session", "export_vars", "export_funcs", "load_data", "save_data",
            "list_datasets"
        ]
        if parts.count > 1 || !administrative.contains(first) {
            if case .void = value { return value }
            if case .plot = value { return value }
            if case .dataFrame = value { return value }
            variableStore.set(name: "ans", value: value)
        }
        return value
    }

    private func step(_ text: String, previous: OperationResult?, piped: Bool, mode: Mode) throws -> OperationResult {
        let words = try CommandText.split(text)
        guard let name = words.first else { throw OperationError.parsingError("Enter a calculation") }
        var arguments = Array(words.dropFirst())

        if let eq = text.firstIndex(of: "=") {
            let variable = text[..<eq].trimmingCharacters(in: .whitespaces)
            if CommandText.valid(variable) {
                let expression = String(text[text.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                return try assign(variable, expression, previous: previous, mode: mode)
            }
        }
        if name == "set" || name == "persist" {
            guard mode == .commit, let key = arguments.first else {
                throw OperationError.invalidValue("Use set radius 12 or persist radius")
            }
            let variable = key.hasPrefix("$") ? String(key.dropFirst()) : key
            guard CommandText.valid(variable) else { throw OperationError.invalidValue("Choose a variable name other than ans") }
            if arguments.count == 1 {
                if name == "persist", let value = variableStore.get(name: variable) {
                    variableStore.persist(name: variable)
                    return value
                }
                if piped, let previous, CommandText.valid(variable) {
                    variableStore.set(name: variable, value: previous, persist: name == "persist")
                    return previous
                }
                throw OperationError.invalidValue("Enter a value after \(variable)")
            }
            let literal = text.dropFirst(name.count).drop(while: \.isWhitespace).dropFirst(key.count)
                .trimmingCharacters(in: .whitespaces)
            return try assign(variable, literal, previous: previous, mode: mode, persist: name == "persist", allowText: true)
        }

        if words.count == 1 {
            if ["$", "ans", "$ans"].contains(name.lowercased()) { return try answer(previous) }
            if let variable = variableStore.get(name: name.hasPrefix("$") ? String(name.dropFirst()) : name) { return variable }
            // Keep the direct JSON path for large data. Lists with
            // expressions and nested calls use the formula grammar below.
            if name.hasPrefix("["), let literal = try? array(name) { return literal }
        }

        let op = registry.getOperation(name: name)
        let function = functionRegistry.getFunction(name: name)
        let math = arguments.first?.first.map { "+-*/%^!(×÷−".contains($0) } == true
        if (op == nil && function == nil) || (op?.arguments.isEmpty == true && math) ||
            (arguments.first?.first == "(" && op?.category != .calculus) {
            if op == nil && function == nil && CommandText.valid(name) && !math && name != "pi" && name != "e" && name != "π" && name != "tau" {
                throw OperationError.operationNotFound(name)
            }
            return try expression(Formula.parse(text), previous: previous, mode: mode)
        }
        if let op {
            if mode == .preview && !Self.previewCategories.contains(op.category) {
                throw OperationError.invalidValue("Run the command to see its result")
            }
            if mode != .commit && !Self.safeCategories.contains(op.category) {
                throw OperationError.invalidValue("Only calculations can run inside a formula")
            }
            if name == "eval" {
                guard arguments.count == 1 else { throw OperationError.invalidArgumentCount(expected: 1, got: arguments.count) }
                return try run(arguments[0], fromFile: false)
            }
            if name == "run" { return try runFile(arguments) }
        }

        let explicit = arguments.contains { ["$", "ans", "$ans"].contains($0.lowercased()) }
        if piped && !explicit { arguments.insert("$", at: 0) }

        if let op, op.category == .controlFlow {
            let typed: [OperationResult] = try arguments.map { word in
                if ["$", "ans", "$ans"].contains(word.lowercased()) { return try answer(previous) }
                let key = word.hasPrefix("$") ? String(word.dropFirst()) : word
                if let value = variableStore.get(name: key) { return value }
                guard !word.hasPrefix("$") else { throw OperationError.variableNotFound(key) }
                return .controlArgument(word.replacingOccurrences(of: "−", with: "-"))
            }
            return try op.execute(args: typed)
        }

        if Self.unaryExpressionCommands.contains(name), arguments.count > 1, let op {
            let value = try expression(Formula.parse(arguments.joined(separator: " ")), previous: previous, mode: mode)
            return try invoke(op, args: [value], previous: previous, mode: mode)
        }
        let literalArguments: Set<OperationCategory> = [.dataAnalysis, .dataTransform, .plotting, .calculus, .export]
        var args: [OperationResult] = []
        for token in arguments {
            if ["get", "unset", "undef"].contains(name) {
                args.append(.string(token.hasPrefix("$") ? String(token.dropFirst()) : token))
            } else if ["$", "ans", "$ans"].contains(token.lowercased()) {
                args.append(try answer(previous))
            } else if token.hasPrefix("$") {
                let key = String(token.dropFirst())
                guard let value = variableStore.get(name: key) else { throw OperationError.variableNotFound(key) }
                args.append(value)
            } else if let value = variableStore.get(name: token), !literalArguments.contains(op?.category ?? .userFunctions) {
                args.append(value)
            } else if token.hasPrefix("["), Self.aggregates.contains(name) {
                if let numbers = try? array(token) { args.append(numbers) }
                else { args.append(try expression(Formula.parse(token), previous: previous, mode: mode)) }
            } else if Self.unaryExpressionCommands.contains(name), Double(token) == nil {
                args.append(try expression(Formula.parse(token), previous: previous, mode: mode))
            } else {
                let token = token.replacingOccurrences(of: "−", with: "-")
                args.append(function == nil ? .string(token) : .legacy(token))
            }
        }
        if let function {
            guard mode != .preview else { throw OperationError.invalidValue("Run to evaluate the function") }
            return try call(function, args: args, previous: previous)
        }
        guard let op else { throw OperationError.operationNotFound(name) }
        return try invoke(op, args: args, previous: previous, mode: mode)
    }

    private func assign(_ name: String, _ expression: String, previous: OperationResult?,
                        mode: Mode, persist: Bool = false, allowText: Bool = false) throws -> OperationResult {
        guard mode == .commit, CommandText.valid(name), !expression.isEmpty else {
            throw OperationError.invalidValue("Use a variable name followed by a value")
        }
        let result: OperationResult
        if expression.first == "\"" || expression.first == "'" {
            let words = try CommandText.split(expression)
            guard words.count == 1 else { throw OperationError.invalidValue("Quote a single string") }
            result = .string(words[0])
        } else if allowText && ["true", "false", "yes", "no"].contains(expression.lowercased()) {
            result = .boolean(["true", "yes"].contains(expression.lowercased()))
        } else if allowText && CommandText.valid(expression) && registry.getOperation(name: expression) == nil &&
                    !variableStore.exists(name: expression) && !functionRegistry.exists(name: expression) {
            result = .string(expression)
        } else {
            result = try evaluate(expression, previous: previous, mode: .function)
        }
        variableStore.set(name: name, value: result, persist: persist)
        return result
    }

    private func array(_ text: String) throws -> OperationResult {
        let data = Data(text.utf8)
        if let values = try? JSONDecoder().decode([Double].self, from: data) { return .array(values) }
        return .matrix(try MatrixInput.parse(text))
    }

    private func answer(_ previous: OperationResult?) throws -> OperationResult {
        guard let previous else { throw OperationError.invalidValue("No previous answer. Run a calculation first.") }
        return previous
    }

    private func call(_ fn: UserFunction, args: [OperationResult], previous: OperationResult?) throws -> OperationResult {
        guard fn.parameters.count == args.count else {
            throw OperationError.invalidArgumentCount(expected: fn.parameters.count, got: args.count)
        }
        variableStore.pushScope()
        defer { variableStore.popScope() }
        for (key, value) in zip(fn.parameters, args) {
            variableStore.set(name: key, value: value)
        }
        return try evaluate(fn.body, previous: previous, mode: .function)
    }

    private func runFile(_ arguments: [String]) throws -> OperationResult {
        guard let filename = arguments.first, !filename.isEmpty, arguments.count <= 2 else {
            throw OperationError.invalidValue("Use run filename.mathcli with an optional true or false")
        }
        let flag = arguments.count == 2 ? arguments[1].lowercased() : "false"
        guard ["true", "false", "yes", "no", "1", "0"].contains(flag) else {
            throw OperationError.invalidValue("Use true or false for verbose output")
        }
        // Nested scripts resolve paths relative to the calling file, then
        // go through the same sandbox check as a top-level file.
        let path = scriptFiles.last.map { URL(fileURLWithPath: filename, relativeTo: $0.deletingLastPathComponent()).path }
        let url = try WorkspaceFiles.resolve(path ?? filename).standardizedFileURL.resolvingSymlinksInPath()
        guard !scriptFiles.contains(url) else {
            throw OperationError.invalidValue("Recursive script call to \(url.lastPathComponent)")
        }
        scriptFiles.append(url)
        defer { scriptFiles.removeLast() }
        return try run(ScriptSource.load(url), fromFile: true, verbose: ["true", "yes", "1"].contains(flag))
    }

    private func run(_ script: String, fromFile: Bool, verbose: Bool = false) throws -> OperationResult {
        guard script.utf8.count <= 65536 else { throw OperationError.invalidValue("Script too long") }
        // A script can read the notebook, but ordinary assignments (including
        // intermediate answers) must unwind on success and on error.
        variableStore.pushScope()
        defer { variableStore.popScope() }
        var last: OperationResult?
        var previous: OperationResult?
        var trace = ""
        var count = 0
        let lines = script.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        for (number, line) in lines.enumerated() {
            let source = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if source.isEmpty || source.hasPrefix("#") { continue }
            do {
                for statement in try CommandText.split(source, separator: ";") where !statement.isEmpty {
                    let result = try evaluate(statement, previous: previous, mode: .commit)
                    count += 1
                    if verbose && trace.utf8.count < 65536 {
                        trace += "\n[\(number + 1)] \(statement)\n  → \(result.description.prefix(1024))"
                    }
                    last = result
                    let command = statement.split(whereSeparator: \.isWhitespace).first
                    if command == "clear_vars" { previous = nil }
                    else if !["def", "funcs", "vars", "undef", "unset", "export_vars", "export_funcs", "export_session"].contains(command ?? "") {
                        previous = result
                    }
                }
            } catch {
                throw OperationError.executionError("Line \(number + 1) · \(error.localizedDescription)")
            }
        }
        guard fromFile else { return last ?? .string("Script completed (no output)") }
        let noun = count == 1 ? "command" : "commands"
        if !verbose, let last { trace = "\n  = " + String(last.description.prefix(65536)) }
        return .string("Script completed · \(count) \(noun)" + trace)
    }

    private static let aliases = [
        "pow": "power", "avg": "mean", "average": "mean", "arcsin": "asin", "arccos": "acos",
        "arctan": "atan", "radians": "to_radians", "degrees": "to_degrees"
    ]
    private static let aggregates: Set<String> = ["sum", "min", "max", "mean", "median", "mode",
        "product", "gcd", "lcm", "range", "count", "variance", "stdev", "std_dev", "pop_variance", "pop_std_dev"]
    // These commands treat the entire space-separated tail as one formula.
    static let unaryExpressionCommands: Set<String> = ["sin", "cos", "tan", "sqrt", "abs", "ln", "log10",
        "exp", "ceil", "floor", "trunc", "to_degrees", "to_radians", "factorial"]
    private static let previewCategories: Set<OperationCategory> = [.basicArithmetic, .advancedMath, .constants,
        .trigonometry, .conversions, .geometry, .statistics]
    private static let safeCategories = previewCategories.union([.complexNumbers, .calculus, .combinatorics,
        .controlFlow, .numberTheory, .matrix])

    /// Graph and calculus samplers need real values at every point. The
    /// command editor also supports complex numbers, lists and matrices.
    func numeric(_ formula: Formula, bindings: [String: Double] = [:]) throws -> Double {
        let value = try expression(formula, previous: variableStore.get(name: "ans"), mode: .preview, bindings: bindings)
        guard let n = value.scalar else { throw OperationError.invalidValue("A real value is required here") }
        return n
    }

    private func expression(_ formula: Formula, previous: OperationResult?, mode: Mode,
                            bindings: [String: Double] = [:]) throws -> OperationResult {
        try formula.evaluate(lookup: { name in
            let key = name.hasPrefix("$") && name != "$" ? String(name.dropFirst()) : name
            if let bound = bindings[key] { return .number(bound) }
            if key == "$" || key == "ans" { return try self.answer(previous) }
            if let value = self.variableStore.get(name: key) { return value }
            if key == "π" { return .number(Double.pi) }
            if let constant = self.registry.getOperation(name: key.lowercased()), constant.arguments.isEmpty,
               constant.category == .constants || ["pi", "e"].contains(constant.name) {
                return try constant.execute(args: [])
            }
            throw OperationError.variableNotFound(key)
        }, call: { name, args in
            let key = Self.aliases[name] ?? name.lowercased()
            if key == "cbrt", args.count == 1, let n = args[0].scalar { return .number(cbrt(n)) }
            if key == "sqrt", args.count == 1 { return try ExpressionArithmetic.unary("√", args[0]) }
            if mode != .preview, let fn = self.functionRegistry.getFunction(name: name) {
                return try self.call(fn, args: args, previous: previous)
            }
            guard let op = self.registry.getOperation(name: key),
                  (mode == .preview ? Self.previewCategories : Self.safeCategories).contains(op.category) ||
                    (key == "rolling_mean" && mode != .preview) else {
                throw OperationError.operationNotFound(name)
            }
            // In a chart, a single call such as sin(x) runs hundreds of
            // times. Pass the sample directly to the registered operation
            // instead of formatting a Double as text and parsing it again.
            if args.count == 1, case .number(let n) = args[0], !op.isVariadic,
               op.category == .basicArithmetic || op.category == .trigonometry || op.category == .advancedMath {
                return try op.execute(args: [n])
            }
            return try self.invoke(op, args: args, previous: previous, mode: mode)
        })
    }

    private func invoke(_ op: CalculatorOperation, args operands: [OperationResult],
                        previous: OperationResult?, mode: Mode) throws -> OperationResult {
        if let value = try ExpressionArithmetic.complexCall(op.name, arguments: operands) { return value }
        if Self.aggregates.contains(op.name) {
            // The terminal expands a single trailing list into the remaining
            // variadic arguments. An earlier list is not a scalar operand.
            for case .array in operands.dropLast() {
                throw OperationError.invalidValue("Give \(op.name) separate numbers or a list at the end")
            }
        }
        let args = operands.map(\.argument)
        if op.category == .export {
            return try TerminalFiles.execute(op.name, args, snapshot: sessionForExport, restore: importNotebook)
        }
        if op.category == .dataAnalysis || op.category == .dataTransform {
            if let table = try TableLibrary.shared.execute(op.name, args) { return try table.checked() }
        }
        if op.category == .plotting {
            let plot = try PlotSnapshot.make(op.name, args, engine: self)
            guard plot.valid else { throw OperationError.invalidValue("Too many samples or invalid plot range") }
            return .plot(plot)
        }
        if op.category == .matrix { return try MatrixInput.invoke(op, args) }
        if op.category == .calculus, let result = try Algebra.calculate(op.name, args, using: self) {
            return try result.checked()
        }
        if op.name == "partial" {
            guard args.count == 3 else { throw OperationError.invalidArgumentCount(expected: 3, got: args.count) }
            return try DerivativeOperation.execute(args: args)
        }
        var values = args
        if op.isVariadic && !["divergence", "correlation_matrix", "plot_scatter"].contains(op.name) {
            values = try args.flatMap { text -> [String] in
                guard text.hasPrefix("[") && !text.hasPrefix("[[") else { return [text] }
                guard text.hasSuffix("]") else { throw OperationError.invalidValue("Invalid list") }
                return text.dropFirst().dropLast().components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        return try op.execute(args: values)
    }
}
