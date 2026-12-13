//
//  MathOperation.swift
//  MathCLI
//
//  Core protocol for all mathematical operations
//

import Foundation

/// Category classification for operations
enum OperationCategory: String, CaseIterable, Codable {
    case basicArithmetic = "Basic Arithmetic"
    case trigonometry = "Trigonometry"
    case advancedMath = "Advanced Math"
    case statistics = "Statistics"
    case complexNumbers = "Complex Numbers"
    case matrix = "Matrix Operations"
    case calculus = "Calculus"
    case numberTheory = "Number Theory"
    case combinatorics = "Combinatorics"
    case geometry = "Geometry"
    case constants = "Constants"
    case conversions = "Unit Conversions"
    case variables = "Variables"
    case controlFlow = "Control Flow"
    case userFunctions = "User Functions"
    case scripts = "Scripts"
    case dataAnalysis = "Data Analysis"
    case dataTransform = "Data Transformation"
    case plotting = "Plotting"
    case export = "Export/Integration"
}

/// Result type for operation execution
enum OperationResult: Codable {
    case number(Double)
    case integer(Int)
    case string(String)
    case boolean(Bool)
    case array([Double])
    case matrix([[Double]])
    case complex(real: Double, imaginary: Double)
    case dictionary([String: Double])
    case integerMapping([Int: Int])
    case dataFrame(DataFrame)
    case plot(PlotSnapshot)
    case report(Data)
    case void

    var description: String {
        switch self {
        case .number(let value):
            return formatNumber(value)
        case .integer(let value):
            return "\(value)"
        case .string(let value):
            return "\"\(value)\""
        case .boolean(let value):
            return value ? "true" : "false"
        case .array(let values):
            return "[\(values.map { formatNumber($0) }.joined(separator: ", "))]"
        case .matrix(let rows):
            let formattedRows = rows.map { row in
                "[\(row.map { formatNumber($0) }.joined(separator: ", "))]"
            }
            return "[\n  \(formattedRows.joined(separator: ",\n  "))\n]"
        case .complex(let real, let imaginary):
            let sign = imaginary < 0 ? "−" : "+"
            return "\(formatNumber(real)) \(sign) \(formatNumber(abs(imaginary)))i"
        case .integerMapping(let values):
            let pairs = values.keys.sorted().map { "\($0): \(values[$0] ?? 0)" }
            return "{\(pairs.joined(separator: ", "))}"
        case .dictionary(let dict):
            let pairs = dict.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { "\"\($0)\": \(formatNumber(dict[$0] ?? 0))" }
            return "{\(pairs.joined(separator: ", "))}"
        case .plot(let graph): return graph.summary
        case .report(let data): return String(decoding: data, as: UTF8.self)
        case .dataFrame(let df):
            return df.description
        case .void:
            return ""
        }
    }

    private func formatNumber(_ value: Double) -> String {
        Self.format(value)
    }

    /// Presentation is deliberately independent from storage and expression inputs.
    static func format(_ value: Double) -> String {
        if value == 0 { return "0" }
        if let whole = Int(exactly: value) { return String(whole) }
        return String(format: "%.15g", value)
    }

    func displayed(places: Int) -> String {
        switch self {
        case .string(let text): return text
        case .complex(let real, let imaginary):
            let x = Self.number(real).displayed(places: places)
            let y = Self.number(abs(imaginary)).displayed(places: places)
            return "\(x) \(imaginary < 0 ? "−" : "+") \(y)i"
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

    var argument: String {
        switch self {
        case .number(let n): return Int(exactly: n).map(String.init) ?? String(n)
        case .string(let text): return text
        case .complex(let real, let imaginary):
            let sign = imaginary.sign == .minus ? "-" : "+"
            return "(\(real)\(sign)\(abs(imaginary))j)"
        case .array(let array): return "[" + array.map { String($0) }.joined(separator: ",") + "]"
        case .matrix(let rows):
            return "[" + rows.map { OperationResult.array($0).argument }.joined(separator: ",") + "]"
        default: return description
        }
    }

    func checked() throws -> Self {
        let finite: Bool
        switch self {
        case .number(let n): finite = n.isFinite
        case .complex(let r, let i): finite = r.isFinite && i.isFinite
        case .array(let values): finite = values.allSatisfy(\.isFinite)
        case .matrix(let rows): _ = try MatrixInput.parse(rows); finite = true
        case .report(let data): finite = data.count <= TerminalDocument.limit && (try? JSONSerialization.jsonObject(with: data)) != nil
        case .plot(let graph): finite = graph.valid
        case .dataFrame(let table): try table.validate(); finite = true
        case .dictionary(let dict): finite = dict.values.allSatisfy(\.isFinite)
        default: finite = true
        }
        guard finite else {
            throw OperationError.invalidValue("The result must be finite. Check the input range.")
        }
        return self
    }

    var scalar: Double? {
        switch self {
        case .number(let n): return n
        case .integer(let n): return Double(n)
        case .boolean(let b): return b ? 1 : 0
        default: return nil
        }
    }
}

/// The parser, the operation registry and custom keypad use identical numeric rules.
enum Calculation {
    static func number(_ raw: Any, _ label: String = "value") throws -> Double {
        let value = raw as? Double ?? (raw as? Int).map(Double.init) ?? Double(String(describing: raw))
        guard let value, value.isFinite else {
            throw OperationError.invalidArgumentType(argument: label, expected: "finite number", got: String(describing: raw))
        }
        return value
    }

    static func integer(_ raw: Any, _ label: String = "value") throws -> Int {
        if let n = raw as? Int { return n }
        if let text = raw as? String, let n = Int(text) { return n }
        // Don't silently round decimal strings beyond the precision of Double.
        let n = try number(raw, label)
        guard abs(n) < 9_007_199_254_740_992, let integer = Int(exactly: n) else {
            throw OperationError.invalidArgumentType(argument: label, expected: "integer", got: String(describing: raw))
        }
        return integer
    }

    static func modulo(_ a: Double, _ b: Double) throws -> Double {
        guard b != 0 else { throw OperationError.divisionByZero }
        let r = a.truncatingRemainder(dividingBy: b)
        return r != 0 && r.sign != b.sign ? r + b : r
    }

    static func factorial(_ value: Double) throws -> OperationResult {
        guard value >= 0, value.rounded() == value else {
            throw OperationError.invalidValue("Factorial requires a non-negative integer")
        }
        guard value <= 170 else { throw OperationError.invalidValue("Factorial input too large (max 170)") }
        let n = Int(value)
        if n < 2 { return .integer(1) }
        if n <= 20 { return .integer((2...n).reduce(1, *)) }
        return .number((2...n).reduce(1.0) { $0 * Double($1) })
    }

    nonisolated static func null(_ raw: Any) -> Bool {
        ["null", "none", "na", "nan"].contains(String(describing: raw).lowercased())
    }
}

/// Error types for operation execution
enum OperationError: LocalizedError {
    case invalidArgumentCount(expected: Int, got: Int)
    case invalidArgumentType(argument: String, expected: String, got: String)
    case invalidValue(String)
    case divisionByZero
    case negativeSquareRoot
    case constantSeries
    case matrixDimensionMismatch
    case singularMatrix
    case operationNotFound(String)
    case variableNotFound(String)
    case functionNotFound(String)
    case parsingError(String)
    case executionError(String)
    case fileNotFound(String)
    case importError(String)

    var errorDescription: String? {
        switch self {
        case .invalidArgumentCount(let expected, let got):
            return "Invalid argument count: expected \(expected), got \(got)"
        case .invalidArgumentType(let argument, let expected, let got):
            return "Invalid type for '\(argument)': expected \(expected), got \(got)"
        case .invalidValue(let message):
            return "Invalid value: \(message)"
        case .divisionByZero:
            return "Division by zero"
        case .negativeSquareRoot:
            return "A real square root needs a nonnegative number. For a complex root, try csqrt -4 0."
        case .constantSeries:
            return "Each series needs at least two distinct values."
        case .matrixDimensionMismatch:
            return "Matrix dimension mismatch"
        case .singularMatrix:
            return "Matrix is singular (not invertible)"
        case .operationNotFound(let name):
            return "Operation '\(name)' not found. Use 'help' to see available operations."
        case .variableNotFound(let name):
            return "Variable '\(name)' not found. Use 'vars' to see available variables."
        case .functionNotFound(let name):
            return "Function '\(name)' not found. Use 'funcs' to see available functions."
        case .parsingError(let message):
            return "Parsing error: \(message)"
        case .executionError(let message):
            return "Execution error: \(message)"
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .importError(let message):
            return "Import error: \(message)"
        }
    }
}

/// Protocol that all mathematical operations must conform to
protocol MathOperation {
    /// Unique identifier for the operation
    static var name: String { get }

    /// List of parameter names
    static var arguments: [String] { get }

    /// Help text describing the operation
    static var help: String { get }

    /// Category classification
    static var category: OperationCategory { get }

    /// Whether the operation accepts variable number of arguments
    static var isVariadic: Bool { get }

    /// Execute the operation with given arguments
    /// - Parameter args: Array of arguments (can be Any type - Double, String, Bool, Array, etc.)
    /// - Returns: Result of the operation
    /// - Throws: OperationError if execution fails
    static func execute(args: [Any]) throws -> OperationResult
}

// Default implementation for non-variadic operations
extension MathOperation {
    static var isVariadic: Bool { false }
    
    // MARK: - Helper Functions
    
    static func parseDouble(_ value: Any, argumentName: String) throws -> Double {
        try Calculation.number(value, argumentName)
    }

    static func parseInt(_ value: Any, argumentName: String) throws -> Int {
        try Calculation.integer(value, argumentName)
    }

    static func parseDoubleArray(_ value: Any, argumentName: String) throws -> [Double] {
        if let numbers = value as? [Double], !numbers.isEmpty, numbers.allSatisfy(\.isFinite) {
            return numbers
        }
        guard let text = value as? String else {
            throw OperationError.invalidValue("\(argumentName) requires a numeric array")
        }
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("[") && raw.hasSuffix("]") { raw = String(raw.dropFirst().dropLast()) }
        return try raw.components(separatedBy: ",").map {
            try Calculation.number($0.trimmingCharacters(in: .whitespaces), argumentName)
        }
    }
}

/// The table result preserves its rows and labels through a session round trip.
struct DataFrame: Codable, CustomStringConvertible {
    var columns: [String] { didSet { terminalSource = nil } }
    var data: [[String?]] { didSet { terminalSource = nil } }
    // A terminal table may have a named index, numeric-looking strings,
    // boolean columns, nulls or a Series name. Keep the original types when
    // the table travels back unchanged. Any edit invalidates this snapshot.
    var terminalSource: Data?

    var description: String {
        let preview = data.prefix(10).map { $0.map { $0 ?? "—" }.joined(separator: "  ·  ") }
        var lines = [columns.joined(separator: "  ·  ")] + preview
        if data.count > 10 { lines.append("\(data.count - 10) more rows") }
        return lines.joined(separator: "\n")
    }
}
