import Foundation

/// A formula is parsed once. Graph sampling and numerical integration can then
/// substitute x without reparsing text, executing a command or changing ans.
indirect enum Formula {
    case number(Double)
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

    func evaluate(lookup: (String) throws -> Double,
                  call: (String, [Double]) throws -> Double) throws -> Double {
        let result: Double
        switch self {
        case .number(let n): result = n
        case .name(let name): result = try lookup(name)
        case .unary(let sign, let term):
            let n = try term.evaluate(lookup: lookup, call: call)
            switch sign {
            case "!": result = try Calculation.factorial(n).scalar ?? .nan
            case "√": result = sqrt(n)
            case "-": result = -n
            default: result = n
            }
        case .binary(let op, let lhs, let rhs):
            let a = try lhs.evaluate(lookup: lookup, call: call)
            let b = try rhs.evaluate(lookup: lookup, call: call)
            switch op {
            case "+": result = a + b
            case "-": result = a - b
            case "*": result = a * b
            case "/":
                guard b != 0 else { throw OperationError.divisionByZero }
                result = a / b
            case "%": result = try Calculation.modulo(a, b)
            case "^": result = pow(a, b)
            default: throw OperationError.parsingError("Unknown operator \(op)")
            }
        case .call(let name, let terms):
            result = try call(name, terms.map { try $0.evaluate(lookup: lookup, call: call) })
        }
        guard result.isFinite else {
            throw OperationError.invalidValue("The expression must have a finite result")
        }
        return result
    }
}

private struct FormulaReader {
    private let text: [Character]
    private var i = 0
    private var tokenCount = 0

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
        return .number(value)
    }

    private mutating func atom(_ depth: Int) throws -> Formula {
        skip()
        let c = next
        if c == "+" || c == "-" || c == "√" {
            i += 1
            return .unary(c, try read(30, depth + 1))
        }
        if take("(") {
            let term = try read(0, depth + 1)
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
            var args: [Formula] = []
            skip()
            if !take(")") {
                repeat { args.append(try read(0, depth + 1)) } while take(",")
                guard take(")") else { throw OperationError.parsingError("Missing closing parenthesis") }
            }
            return .call(name, args)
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
            let adjacent = i == end && i > 0 && (text[i - 1].isNumber || "!)".contains(text[i - 1]))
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
