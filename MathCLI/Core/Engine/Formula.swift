import Foundation

/// A formula is parsed once. Graph sampling and numerical integration can then
/// substitute x without reparsing text, executing a command or changing ans.
indirect enum Formula {
    case number(Double)
    case imaginary(Double)
    case list([Formula])
    case name(String)
    case unary(Character, Formula)
    case binary(Character, Formula, Formula)
    case call(String, [Formula])

    static func parse(_ source: String) throws -> Formula {
        var parser = try FormulaReader(source)
        let expression = try parser.read()
        guard parser.atEnd else { throw OperationError.parsingError("Unexpected text after the expression") }
        return expression
    }

    /// Reuse the evaluator's precedence and binding rules for display while
    /// keeping the exact spelling of every number (including trailing zeroes).
    /// This path never looks up a variable or evaluates a function.
    static func forDisplay(_ source: String) throws -> (expression: Formula, numbers: [String]) {
        var parser = try FormulaReader(source)
        parser.literals = []
        let expression = try parser.read()
        guard parser.atEnd else { throw OperationError.parsingError("Unexpected text after the expression") }
        return (expression, parser.literals ?? [])
    }

    func evaluate(lookup: (String) throws -> OperationResult,
                  call: (String, [OperationResult]) throws -> OperationResult) throws -> OperationResult {
        switch self {
        case .number(let n): return .number(n)
        case .imaginary(let n): return .complex(real: 0, imaginary: n)
        case .name(let name): return try lookup(name)
        case .unary(let sign, let term):
            return try ExpressionArithmetic.unary(sign, term.evaluate(lookup: lookup, call: call))
        case .binary(let op, let lhs, let rhs):
            let a = try lhs.evaluate(lookup: lookup, call: call)
            let b = try rhs.evaluate(lookup: lookup, call: call)
            return try ExpressionArithmetic.binary(op, a, b)
        case .call(let name, let terms):
            return try call(name, terms.map { try $0.evaluate(lookup: lookup, call: call) }).checked()
        case .list(let items):
            let values = try items.map { try $0.evaluate(lookup: lookup, call: call) }
            if let first = values.first, case .array = first {
                let rows: [[Double]] = try values.map {
                    guard case .array(let row) = $0 else { throw OperationError.invalidValue("Use a rectangular matrix") }
                    return row
                }
                return try OperationResult.matrix(rows).checked()
            }
            return try .array(values.map {
                guard let n = $0.scalar else { throw OperationError.invalidValue("Use real numbers in a list") }
                return n
            })
        }
    }
}

private struct FormulaReader {
    private let text: [Character]
    private var i = 0
    private var tokenCount = 0
    var literals: [String]?

    init(_ source: String) throws {
        guard source.utf8.count <= 8_192 else { throw OperationError.parsingError("Expression too long") }
        text = Array(source.replacingOccurrences(of: "**", with: "^")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-"))
    }

    var atEnd: Bool { i == text.count }
    private var next: Character { atEnd ? "\0" : text[i] }
    private mutating func skip() { while next.isWhitespace { i += 1 } }
    private mutating func take(_ char: Character) -> Bool {
        if next == char { i += 1; return true }
        return false
    }

    private mutating func number() throws -> Formula {
        let start = i
        while next.isNumber || next == "_" { i += 1 }
        if take(".") { while next.isNumber || next == "_" { i += 1 } }
        if next == "e" || next == "E" {
            let mark = i
            i += 1
            if next == "+" || next == "-" { i += 1 }
            if next.isNumber {
                while next.isNumber || next == "_" { i += 1 }
            } else { i = mark }
        }
        let token = String(text[start..<i])
        if token.contains("_") {
            for p in start..<i where text[p] == "_" {
                guard p > start, p + 1 < i, text[p-1].isNumber, text[p+1].isNumber else {
                    throw OperationError.parsingError("Use underscores only between digits")
                }
            }
        }
        guard let value = Double(token.filter { $0 != "_" }), value.isFinite else {
            throw OperationError.parsingError("Invalid number \(token)")
        }
        literals?.append(token)
        if take("j") || take("J") { return .imaginary(value) }
        return .number(value)
    }

    /// Function arguments, list literals and tuples share a comma grammar.
    /// A trailing comma is allowed. Empty elements between commas are not.
    private mutating func items(until closing: Character, depth: Int) throws -> [Formula] {
        var values: [Formula] = []
        skip()
        while !take(closing) {
            values.append(try read(0, depth + 1))
            skip()
            if take(closing) { break }
            guard take(",") else { throw OperationError.parsingError("Expected a comma or closing bracket") }
            skip()
        }
        return values
    }

    private mutating func atom(_ depth: Int) throws -> Formula {
        skip()
        let c = next
        if c == "+" || c == "-" {
            i += 1
            return .unary(c, try read(30, depth + 1))
        }
        if take("√") {
            skip()
            // Parenthesized roots bind like sqrt(...). For √9! the
            // factorial belongs to 9. For √(9)! it belongs to the root.
            if take("(") { return .call("sqrt", try items(until: ")", depth: depth)) }
            return .unary("√", try read(41, depth + 1))
        }
        if take("[") { return .list(try items(until: "]", depth: depth)) }
        if take("(") {
            let term = try read(0, depth + 1)
            if take(",") { return .list([term] + (try items(until: ")", depth: depth))) }
            guard take(")") else { throw OperationError.parsingError("Missing closing parenthesis") }
            return term
        }
        if c.isNumber || c == "." { return try number() }
        if c.isLetter || c == "_" || c == "$" {
            let start = i
            i += 1
            while next.isLetter || next.isNumber || next == "_" { i += 1 }
            let name = String(text[start..<i])
            skip()
            guard take("(") else { return .name(name) }
            return .call(name, try items(until: ")", depth: depth))
        }
        throw OperationError.parsingError("Expected number, variable or function")
    }

    mutating func read(_ minimum: Int = 0, _ depth: Int = 0) throws -> Formula {
        tokenCount += 1
        guard depth < 48, tokenCount <= 256 else { throw OperationError.parsingError("Expression too complex") }
        var left = try atom(depth)
        while true {
            let end = i
            skip()
            if take("!") {
                tokenCount += 1
                guard tokenCount <= 256 else { throw OperationError.parsingError("Too many factorials") }
                left = .unary("!", left)
                continue
            }
            var op = next
            let precedence: Int
            let imaginary = i >= 2 && "jJ".contains(text[i - 1]) && (text[i - 2].isNumber || text[i - 2] == ".")
            let adjacent = i == end && i > 0 && (text[i - 1].isNumber || "!)".contains(text[i - 1]) || imaginary || text[i - 1] == ".")
            let implicit = adjacent && (op.isLetter || op == "(" || op == "√" || op == "$")
            if implicit { op = "*" }
            switch op {
            case "+", "-": precedence = 10
            case "*", "/", "%": precedence = 20
            case "^": precedence = 40
            default: return left
            }
            if precedence < minimum { return left }
            if !implicit { i += 1 }
            let rhs = try read(op == "^" ? precedence : precedence + 1, depth + 1)
            left = .binary(op, left, rhs)
        }
    }
}
