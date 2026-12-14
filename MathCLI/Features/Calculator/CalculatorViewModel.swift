import Foundation
import Observation

enum WorkspaceSheet: Identifiable {
    case notebooks, history, settings, commands, memory, recipes, pro, detail(UUID), share([SharedCalculation])
    case reference(String)
    case latex(SharedCalculation)

    var id: String {
        switch self {
        case .notebooks: "notebooks"
        case .history: "history"
        case .settings: "settings"
        case .commands: "commands"
        case .reference(let name): "command." + name
        case .memory: "memory"
        case .recipes: "recipes"
        case .pro: "pro"
        case .share: "share"
        case .latex: "latex"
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
    var dismissKeyboard = 0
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
        previewSteps = engine.previewSteps(KeypadEdit.completed(source))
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
        do {
            if key == "MR" { edit(try KeypadEdit.recall(old, into: input)); return }
            session.calculatorMemory = try KeypadEdit.memory(key, current: old, input: input, engine: engine)
            history.saveHistory()
        } catch { self.error = error.localizedDescription }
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
