import Foundation
import Observation

enum WorkspaceSheet: Identifiable {
    case notebooks, history, settings, commands, memory, recipes, pro, detail(UUID), share([SharedCalculation])

    var id: String {
        switch self {
        case .notebooks: "notebooks"
        case .history: "history"
        case .settings: "settings"
        case .commands: "commands"
        case .memory: "memory"
        case .recipes: "recipes"
        case .pro: "pro"
        case .share: "share"
        case .detail(let id): id.uuidString
        }
    }
}

extension OperationResult {
    var copyText: String {
        switch self {
        case .number, .array, .matrix, .string, .complex: return argument
        case .dataFrame(let table):
            if let data = try? table.write(format: "csv") { return String(decoding: data, as: UTF8.self) }
            return description
        default: return description
        }
    }

    var canNameResult: Bool {
        switch self {
        case .number, .integer, .complex, .array, .matrix: return true
        default: return false
        }
    }

    func summary(places: Int) -> String {
        switch self {
        case .matrix(let rows): return "Matrix · \(rows.count) × \(rows.first?.count ?? 0)"
        case .dataFrame(let frame): return "Table · \(frame.data.count) rows × \(frame.columns.count) columns"
        case .array(let items) where items.count > 8: return "\(items.count) values"
        case .report: return "View report"
        case .dictionary(let items) where items.count > 4: return "\(items.count) results"
        default: return displayed(places: places)
        }
    }
}

/// Keypad input stays valid as calculator language. A hardware keyboard,
/// pasted command, recipe and keypad all go through the same execution path.
enum KeypadEdit {
    private static let operators = "+-−*/×÷^%"
    private static let endings = ")π!"
    private static let constants = ["ans", "pi", "e", "tau", "golden_ratio", "sqrt2", "sqrt3", "ln2",
                                    "ln10", "speed_of_light", "avogadro", "planck", "boltzmann"]
    private static let paired = ["sin(to_radians(", "cos(to_radians(", "tan(to_radians(",
                                 "to_degrees(asin(", "to_degrees(acos(", "to_degrees(atan(",
                                 "to_degrees(atan2(", "(10^(", "(2^("]

    /// “7 -3” has a subtraction, but “multiply 7 -3” has a negative
    /// argument. Only inspect the current expression on this ambiguous path.
    private static func isUnarySign(after prefix: Substring) -> Bool {
        guard let previous = prefix.last else { return true }
        if !previous.isWhitespace { return operators.contains(previous) || "(,[=|".contains(previous) }
        let boundary = prefix.lastIndex { $0 == "=" || $0 == "|" }
        let start = boundary.map { prefix.index(after: $0) } ?? prefix.startIndex
        let left = prefix[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty else { return true }
        if CommandText.valid(left) {
            let command = OperationRegistry.shared.getOperation(name: left)
            if command?.arguments.isEmpty == false || FunctionRegistry.shared.exists(name: left) { return true }
        }
        return (try? Formula.parse(completed(left))) == nil
    }

    /// Keep a signed value, function call, parenthesized expression or
    /// scientific-notation literal together when applying a postfix key.
    private static func operandStart(in text: String) -> String.Index {
        var start = text.endIndex
        var depth = 0
        while start > text.startIndex {
            let i = text.index(before: start)
            let c = text[i]
            if c == ")" { depth += 1 }
            else if c == "(" && depth > 0 { depth -= 1 }
            else if depth == 0 && (operators.contains(c) || "(,[=|".contains(c) || c.isWhitespace) {
                let prefix = text[..<i]
                if "+-−".contains(c), let e = prefix.last, "eE".contains(e),
                   prefix.dropLast().last?.isNumber == true { start = i; continue }
                if "-−".contains(c), isUnarySign(after: prefix) { return i }
                break
            }
            start = i
        }
        return start
    }

    private static func changingSign(of text: String, continueAnswer: Bool) -> String {
        guard !text.isEmpty else { return continueAnswer ? "−ans" : "−" }
        let start = operandStart(in: text)
        var output = text
        if start < text.endIndex, "-−".contains(text[start]) { output.remove(at: start) }
        else { output.insert("−", at: start) }
        return output
    }

    /// Equals on the numeric keypad completes an unfinished group when the
    /// result would be a valid expression. Typed commands keep strict syntax.
    static func completed(_ input: String) -> String {
        guard input.utf8.count <= 8192, input.contains("(") else { return input }
        let depth = input.reduce(0) { $0 + ($1 == "(" ? 1 : ($1 == ")" ? -1 : 0)) }
        guard (1...48).contains(depth) else { return input }
        let candidate = input + String(repeating: ")", count: depth)
        return (try? Formula.parse(candidate)) == nil ? input : candidate
    }

    static func insert(_ key: String, into source: String, continueAnswer: Bool) -> String {
        var text = source
        let last = text.last ?? " "
        if key == "AC" { return "" }
        if key == "delete" {
            for token in paired + constants where text.hasSuffix(token) {
                let start = text.dropLast(token.count)
                if let previous = start.last, previous.isLetter || previous == "_" || previous == "$" ||
                    (previous.isNumber && token == "e") { continue }
                return String(start)
            }
            if last == "(" {
                let name = String(text.dropLast().reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
                if OperationRegistry.shared.getOperation(name: name) != nil || name == "cbrt" {
                    return String(text.dropLast(name.count + 1))
                }
            }
            return String(text.dropLast())
        }
        if key == "±" {
            return changingSign(of: text, continueAnswer: continueAnswer)
        }
        let word = text.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        let symbol = !word.isEmpty && (text.dropLast(word.count).last == "$" ||
            constants.contains(String(word.reversed())))
        let imaginary = "jJ".contains(last) && text.dropLast().last.map { $0.isNumber || $0 == "." } == true
        let endsValue = last.isNumber || endings.contains(last) || imaginary || symbol || last == "."
        if key == "," { return endsValue ? text + "," : text }
        if key == "EE" {
            if text.isEmpty && continueAnswer { return "ans×10^" }
            return endsValue ? text + "×10^" : text + "10^"
        }
        if key == "ⁿ√" {
            if text.isEmpty && continueAnswer { return "ans^(1÷" }
            return endsValue ? text + "^(1÷" : text
        }
        if key == "()" {
            let depth = text.reduce(0) { $0 + ($1 == "(" ? 1 : ($1 == ")" ? -1 : 0)) }
            if endsValue && depth > 0 { return text + ")" }
            return text + (endsValue ? "×(" : "(")
        }
        if key != "%", key.count == 1, let symbol = key.first, operators.contains(symbol) {
            if text.isEmpty {
                if continueAnswer { return "ans" + key }
                return symbol == "−" || symbol == "-" ? key : ""
            }
            if operators.contains(last) {
                if (symbol == "−" || symbol == "-") && "×÷*/^".contains(last) { return text + key }
                if text.count == 1 { return text }
                text.removeLast()
                if "-−".contains(last), let previous = text.last, operators.contains(previous) {
                    text.removeLast()
                }
            }
            return text + key
        }
        if ["x²", "x³", "1/x", "!", "%"].contains(key) {
            if text.isEmpty && continueAnswer { text = "ans" }
            else if !endsValue { return text }
            let start = operandStart(in: text)
            let operand = text[start...]
            let prefix = text[..<start]
            // 1 ÷ 50% means 1 ÷ (50 ÷ 100). Appending ÷100 to the
            // expression would divide the whole result by 100 instead.
            if key == "%" { return "\(prefix)(\(operand)÷100)" }
            // Group the completed square. A following factorial should
            // calculate (2^2)! = 24, and a digit should start a new factor.
            let signed = operand.first.map { "-−".contains($0) } ?? false
            let base = signed ? "(\(operand))" : String(operand)
            if key == "x²" { return "\(prefix)(\(base)^2)" }
            if key == "x³" { return "\(prefix)(\(base)^3)" }
            if key == "1/x" { return "\(prefix)(1÷\(base))" }
            return "\(prefix)\(base)!"
        }
        if key == "." {
            if endings.contains(last) || imaginary || symbol { return text + "×0." }
            let trailing = text.reversed().prefix { $0.isNumber || $0 == "." }
            if trailing.contains(".") { return text }
            return text + (trailing.isEmpty ? "0." : ".")
        }
        if key.first?.isNumber == true {
            if endings.contains(last) || imaginary || symbol { return text + "×" + key }
            if text == "0" { return key }
            return text + key
        }
        if key.hasSuffix("("), text.isEmpty && continueAnswer {
            if ["log(", "atan2(", "to_degrees(atan2(", "combinations(", "permutations(", "mod(",
                "gcd(", "lcm(", "mean(", "sum(", "product(", "std_dev(", "variance(", "median(",
                "min(", "max(", "range("].contains(key) { return key + "ans," }
            return key + "ans" + String(repeating: ")", count: key.filter { $0 == "(" }.count)
        }
        if key == "π" || constants.contains(key) || key.hasSuffix("(") {
            return text + (endsValue ? "×" : "") + key
        }
        return text + key
    }
}

@MainActor
@Observable
final class CalculatorViewModel {
    let sessions: SessionManager
    let engine = OperationExecutor()
    var sheet: WorkspaceSheet?
    var graphing = false
    var error: String?
    private(set) var previewSteps: [OperationExecutor.PreviewStep] = []
    var preview: OperationResult? { previewSteps.last?.result }
    private(set) var keyPress = 0
    private(set) var success = 0
    private(set) var failure = 0
    var commandFilter = ""
    var requestKeyboard = 0
    var copied = false
    private let defaults: UserDefaults

    init(sessions: SessionManager, defaults: UserDefaults? = nil) {
        self.sessions = sessions
        self.defaults = defaults ?? WorkspaceDefaults.current
        engine.sessionForExport = { [weak sessions] in
            guard let session = sessions?.currentSession else { return .current() }
            return NotebookTransfer.terminal(session, includeShared: true)
        }
        engine.importNotebook = { [weak sessions] input in
            guard let sessions else { throw OperationError.importError("Open a notebook first") }
            let copy = try NotebookTransfer.fromTerminal(input)
            try NotebookTransfer.restore([copy], to: sessions)
        }
    }

    var history: HistoryManager { sessions.history }
    var input: String { sessions.draft }
    var visible: [HistoryEntry] {
        guard let session = sessions.currentSession else { return [] }
        return Array(history.entries.prefix(60).prefix { session.shows($0) })
    }
    var last: HistoryEntry? {
        guard let entry = history.entries.first, sessions.currentSession?.shows(entry) == true else { return nil }
        return entry
    }

    func edit(_ text: String) {
        cursor = nil
        sessions.draft = text
        error = nil
        previewSteps = []
    }

    func refreshPreview() {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, error == nil, Double(source) == nil else { previewSteps = []; return }
        previewSteps = engine.previewSteps(source)
    }

    func resetForSession() {
        cursor = nil
        error = nil
        previewSteps = []
        copied = false
    }

    func press(_ key: String) {
        keyPress &+= 1
        if key == "AC" && input.isEmpty {
            clearDisplay()
        } else if key == "delete" && input.isEmpty {
            if let previous = last { edit(previous.command) }
        } else {
            let hasAnswer = input.isEmpty && last != nil && engine.lastResult.isNumericAnswer
            edit(KeypadEdit.insert(key, into: input, continueAnswer: hasAnswer))
        }
    }

    func memory(_ key: String) {
        guard let session = sessions.currentSession else { return }
        let old = session.calculatorMemory
        keyPress &+= 1
        error = nil
        switch key {
        case "MC": session.calculatorMemory = nil
        case "MR":
            guard let old else { error = "Memory is empty. Store a number with MS."; return }
            let token = "(" + OperationResult.number(old).argument + ")"
            let prefix = KeypadEdit.insert("ans", into: input, continueAnswer: false).dropLast(3)
            edit(String(prefix) + token)
            return
        case "MS", "M+", "M−":
            let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = source.isEmpty ? engine.lastResult : engine.preview(KeypadEdit.completed(source))
            guard let n = value?.scalar else {
                error = "Enter a real number or calculate the result before storing it."
                return
            }
            let total = key == "MS" ? n : (old ?? 0) + (key == "M+" ? n : -n)
            guard total.isFinite else { error = "This number is too large for memory."; return }
            session.calculatorMemory = total
        default: return
        }
        history.saveHistory()
    }

    func clearDisplay() {
        edit("")
        sessions.currentSession?.clearedThrough = max(history.entries.first?.timestamp ?? .distantPast, Date())
        sessions.currentSession?.clearedSequence = history.entries.first?.sequenceNumber ?? 0
        history.saveHistory()
    }

    func use(_ text: String, type: Bool = false) {
        edit(text)
        sheet = nil
        if type { requestKeyboard &+= 1 }
    }

    // Text selection belongs to this draft alone, never to a saved session.
    // A missing selection (including iOS 17) inserts at the end.
    private var cursor: (session: UUID?, text: String, range: Range<String.Index>)?

    var selection: Range<String.Index>? {
        guard let cursor, cursor.session == sessions.currentSession?.id,
              cursor.text.utf8.elementsEqual(input.utf8) else { return nil }
        return cursor.range
    }

    func select(_ range: Range<String.Index>?) {
        let text = input
        guard let range, range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex,
              let start = String.Index(range.lowerBound, within: text),
              let end = String.Index(range.upperBound, within: text) else {
            if cursor != nil { cursor = nil }
            return
        }
        if selection != start..<end { cursor = (sessions.currentSession?.id, text, start..<end) }
    }

    private var editRange: Range<String.Index> {
        selection ?? input.endIndex..<input.endIndex
    }

    private func replace(left: String, right: String) {
        edit(left + right)
        let text = input
        let position = text.index(text.startIndex, offsetBy: left.count, limitedBy: text.endIndex) ?? text.endIndex
        select(position..<position)
    }

    var completion: CommandCompletion {
        CommandCompletion(String(input[..<editRange.lowerBound]))
    }

    func complete(_ operation: CalculatorOperation) {
        let stage = completion
        let left = stage.inserting(operation)
        var right = input[editRange.upperBound...]
        if editRange.isEmpty && !stage.fragment.isEmpty {
            // Completing "mul" in the middle of "mult" replaces the final t.
            right = right.drop(while: { $0.isLetter || $0.isNumber || $0 == "_" })
        }
        if left.last == " ", right.first == " " { right = right.dropFirst() }
        replace(left: left, right: String(right))
    }

    func insertSymbol(_ symbol: String) {
        if symbol == "ans" { insertVariable(symbol); return }
        let range = editRange
        let left = String(input[..<range.lowerBound])
        let right = String(input[range.upperBound...])
        var token = symbol
        if symbol == "|" {
            token = (left.last?.isWhitespace == true ? "" : " ") + "|" +
                (right.first?.isWhitespace == true ? "" : " ")
        } else if !range.isEmpty && (symbol == "(" || symbol == "[") {
            token += String(input[range]) + (symbol == "(" ? ")" : "]")
        }
        replace(left: left + token, right: right)
    }

    func insertVariable(_ key: String) {
        let token = key == "ans" ? "ans" : "$" + key
        var left = String(input[..<editRange.lowerBound])
        let right = String(input[editRange.upperBound...])
        if left.last == "$" { left.removeLast() }
        let stage = CommandCompletion(left)
        let command = engineCommand(stage.command) || FunctionRegistry.shared.exists(name: stage.command)
        let isArgument = command && (stage.command == stage.fragment || stage.fragment.contains(where: \.isWhitespace))
        let separator = isArgument ? " " : "×"
        if let tail = left.last, !tail.isWhitespace && !"+-−*/×÷^%(,=|[".contains(tail) {
            left += separator
        }
        let adjacent = right.first.map { $0.isLetter || $0.isNumber || "$(".contains($0) } ?? false
        replace(left: left + token, right: (adjacent ? separator : "") + right)
    }

    private func engineCommand(_ name: String) -> Bool {
        guard let operation = OperationRegistry.shared.getOperation(name: name) else { return false }
        return !operation.arguments.isEmpty
    }

    /// Offer a separate continuation instead of replacing an expression the
    /// user has already typed. The previous result stays at full precision.
    func continuation(for op: CalculatorOperation) -> String? {
        guard !op.arguments.isEmpty, [.basicArithmetic, .advancedMath, .trigonometry, .geometry,
                                       .conversions, .statistics, .numberTheory, .combinatorics].contains(op.category) else {
            return nil
        }
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = op.arguments.count > 1 || op.isVariadic ? " " : ""
        let value = source.isEmpty ? engine.lastResult : preview
        if value?.isComplex == true && !["add", "subtract", "multiply", "divide", "abs", "power", "sum", "product"].contains(op.name) {
            return nil
        }
        if source.isEmpty {
            return value?.isNumericAnswer == true ? op.name + " ans" + suffix : nil
        }
        guard value?.isNumericAnswer == true || Double(source)?.isFinite == true else { return nil }
        return source + " | " + op.name + suffix
    }

    func variableNameIssue(_ name: String) -> String? {
        guard CommandText.valid(name) else {
            return "Start with a letter or underscore. Use up to 80 letters, digits or underscores. Ans is reserved."
        }
        if VariableStore.shared.exists(name: name) { return "That name already holds a value. Choose another." }
        if FunctionRegistry.shared.exists(name: name) || OperationRegistry.shared.getOperation(name: name) != nil ||
           ["π", "help", "history", "clear", "cls", "categories", "ops", "operations"].contains(name) {
            return "This name is already a command or function."
        }
        return nil
    }

    /// A named result is a snapshot. Saving an old calculation must not
    /// execute it again or change the current draft, answer or tape.
    func saveVariable(_ value: OperationResult, named name: String, shared: Bool) throws {
        guard sessions.currentSession != nil, value.canNameResult else {
            throw OperationError.invalidValue("Open a notebook and choose a number, list or matrix.")
        }
        if let issue = variableNameIssue(name) { throw OperationError.invalidValue(issue) }
        VariableStore.shared.set(name: name, value: try value.checked(), persist: shared)
        history.saveHistory()
        sessions.showMemoryWarnings()
        if let warning = history.saveError { throw OperationError.executionError(warning) }
    }

    func openCommands(_ query: String = "") {
        commandFilter = query
        sheet = .commands
    }

    func submit(keypad: Bool = false) {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = keypad ? KeypadEdit.completed(raw) : raw
        guard !command.isEmpty else { return }
        let tuple = command.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        switch tuple.first?.lowercased() {
        case "help", "categories", "ops", "operations":
            edit("")
            openCommands(tuple.count > 1 ? String(tuple[1]) : "")
            return
        case "clear", "cls":
            clearDisplay()
            return
        case "history":
            edit("")
            sheet = .history
            return
        default: break
        }
        do {
            let before = sessions.currentSession
            let value = try engine.execute(command: command)
            if before?.id != sessions.currentSession?.id {
                before?.draft = nil
                resetForSession()
                history.saveHistory()
                success &+= 1
                return
            }
            edit("")
            history.maxEntries = (defaults.object(forKey: "historyLimit") as? Int).map { max(0, $0) } ?? 1000
            let result: String
            if case .string(let string) = value { result = string }
            else { result = value.description }
            history.addEntry(command: command, result: result, value: value)
            sessions.showMemoryWarnings()
            success &+= 1
        } catch {
            // An explicit persist or function in an earlier script step can
            // succeed even if a later step reports an error.
            history.saveHistory()
            sessions.showMemoryWarnings()
            self.error = error.localizedDescription
            previewSteps = []
            failure &+= 1
        }
    }
}
