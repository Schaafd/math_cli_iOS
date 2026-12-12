import Foundation
import Observation

enum WorkspaceSheet: Identifiable {
    case notebooks, history, settings, commands, memory, recipes, pro, detail(HistoryEntry)

    var id: String {
        switch self {
        case .notebooks: "notebooks"
        case .history: "history"
        case .settings: "settings"
        case .commands: "commands"
        case .memory: "memory"
        case .recipes: "recipes"
        case .pro: "pro"
        case .detail(let entry): entry.id.uuidString
        }
    }
}

extension OperationResult {
    var copyText: String {
        switch self {
        case .number, .array, .matrix, .string: return argument
        case .dataFrame(let table):
            if let data = try? table.write(format: "csv") { return String(decoding: data, as: UTF8.self) }
            return description
        default: return description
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

    func displayed(places: Int) -> String {
        switch self {
        case .string(let text): return text
        case .number(let n):
            guard n.isFinite, n != 0, Int(exactly: n) == nil else { return description }
            let count = min(max(0, places), 15)
            if abs(n) < pow(10.0, -Double(max(1, count))) || abs(n) >= 1e15 {
                return String(format: "%.*g", max(1, count), n)
            }
            var text = String(format: "%.*f", count, n)
            if text.contains(".") {
                while text.hasSuffix("0") { text.removeLast() }
                if text.hasSuffix(".") { text.removeLast() }
            }
            return text == "-0" ? "0" : text
        default: return description
        }
    }
}

/// Keypad input stays valid as calculator language. A hardware keyboard,
/// pasted command, recipe and keypad all go through the same execution path.
enum KeypadEdit {
    private static let operators = "+-−*/×÷^%"
    private static let endings = ")π!"
    private static let functions = ["sqrt", "ln", "log", "sin", "cos", "tan", "abs", "exp", "asin", "acos", "atan"]

    static func insert(_ key: String, into source: String, continueAnswer: Bool) -> String {
        var text = source
        let last = text.last ?? " "
        let endsValue = last.isNumber || endings.contains(last) || text.hasSuffix("ans") || last == "."
        if key == "AC" { return "" }
        if key == "delete" {
            if let fn = functions.first(where: { text.hasSuffix($0 + "(") }) {
                // Delete the full inverse trig function instead of leaving an "a".
                let count = ["sin", "cos", "tan"].contains(fn) && text.hasSuffix("a" + fn + "(") ? 2 : 1
                return String(text.dropLast(fn.count + count))
            }
            return String(text.dropLast(text.hasSuffix("ans") ? 3 : 1))
        }
        if key == "±" {
            if text.isEmpty { return continueAnswer ? "−ans" : "−" }
            if text == "−" || text == "-" { return "" }
            if operators.contains(last) && last != "-" && last != "−" { return text + "−" }
            let index = text.lastIndex { operators.contains($0) || $0 == "(" || $0 == "," || $0.isWhitespace }
            if let index, text[index] == "−" || text[index] == "-" {
                let before = text[..<index].last
                if before == nil || before.map({ operators.contains($0) || $0 == "(" || $0 == "," }) == true {
                    text.remove(at: index)
                    return text
                }
            }
            let start = index.map { text.index(after: $0) } ?? text.startIndex
            text.insert("−", at: start)
            return text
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
            }
            return text + key
        }
        if key == "x²" || key == "!" || key == "%" {
            let suffix = key == "x²" ? "^2" : (key == "%" ? "÷100" : "!")
            if text.isEmpty { return continueAnswer ? "ans" + suffix : "" }
            return endsValue ? text + suffix : text
        }
        if key == "." {
            if endings.contains(last) || text.hasSuffix("ans") { return text + "×0." }
            let trailing = text.reversed().prefix { $0.isNumber || $0 == "." }
            if trailing.contains(".") { return text }
            return text + (trailing.isEmpty ? "0." : ".")
        }
        if key.first?.isNumber == true {
            if endings.contains(last) || text.hasSuffix("ans") { return text + "×" + key }
            if text == "0" { return key }
            return text + key
        }
        if key.hasSuffix("("), text.isEmpty && continueAnswer { return key + "ans)" }
        if key == "π" || key == "ans" || key.hasSuffix("(") {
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
    var error: String?
    private(set) var preview: OperationResult?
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
        let cut = sessions.currentSession?.clearedThrough ?? .distantPast
        return Array(history.entries.prefix(60).prefix { $0.timestamp > cut })
    }
    var last: HistoryEntry? {
        guard let entry = history.entries.first,
              entry.timestamp > (sessions.currentSession?.clearedThrough ?? .distantPast) else { return nil }
        return entry
    }

    func edit(_ text: String) {
        sessions.draft = text
        error = nil
        preview = nil
    }

    func refreshPreview() {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, error == nil, Double(source) == nil else { preview = nil; return }
        preview = engine.preview(source)
    }

    func resetForSession() {
        error = nil
        preview = nil
        copied = false
    }

    func press(_ key: String) {
        keyPress &+= 1
        if key == "AC" && input.isEmpty {
            clearDisplay()
        } else if key == "delete" && input.isEmpty {
            if let previous = last { edit(previous.command) }
        } else {
            let hasAnswer = input.isEmpty && last != nil && engine.lastResult.scalar != nil
            edit(KeypadEdit.insert(key, into: input, continueAnswer: hasAnswer))
        }
    }

    func clearDisplay() {
        edit("")
        sessions.currentSession?.clearedThrough = max(history.entries.first?.timestamp ?? .distantPast, Date())
        history.saveHistory()
    }

    func use(_ text: String, type: Bool = false) {
        edit(text)
        sheet = nil
        if type { requestKeyboard &+= 1 }
    }

    func openCommands(_ query: String = "") {
        commandFilter = query
        sheet = .commands
    }

    func submit() {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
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
            if let cut = sessions.currentSession?.clearedThrough, cut >= Date() {
                sessions.currentSession?.clearedThrough = Date().addingTimeInterval(-0.001)
            }
            let result: String
            if case .string(let string) = value { result = string }
            else { result = value.description }
            history.addEntry(command: command, result: result, value: value)
            if let issue = VariableStore.shared.warning { history.saveError = issue }
            success &+= 1
        } catch {
            self.error = error.localizedDescription
            preview = nil
            failure &+= 1
        }
    }
}
