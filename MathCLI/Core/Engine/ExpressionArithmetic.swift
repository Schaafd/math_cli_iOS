import Foundation

/// Expression operators and named arithmetic commands use the same rules.
/// Keep complex components as numbers across pipelines and function scopes.
enum ExpressionArithmetic {
    static func unary(_ op: Character, _ operand: OperationResult) throws -> OperationResult {
        if case .complex(let real, let imaginary) = operand {
            switch op {
            case "+": return operand
            case "-": return .complex(real: -real, imaginary: -imaginary)
            default: throw OperationError.invalidValue("This operator requires a real number")
            }
        }
        guard let n = operand.scalar else { throw OperationError.invalidValue("A number is required") }
        switch op {
        case "!": return try Calculation.factorial(n)
        case "√":
            guard n >= 0 else { throw OperationError.negativeSquareRoot }
            return .number(sqrt(n))
        case "-": return .number(-n)
        case "+": return .number(n)
        default: throw OperationError.parsingError("Unknown operator \(op)")
        }
    }

    static func binary(_ op: Character, _ lhs: OperationResult, _ rhs: OperationResult) throws -> OperationResult {
        if let a = lhs.scalar, let b = rhs.scalar {
            let n: Double
            switch op {
            case "+": n = a + b
            case "-": n = a - b
            case "*": n = a * b
            case "/":
                guard b != 0 else { throw OperationError.divisionByZero }
                n = a / b
            case "%": n = try Calculation.modulo(a, b)
            case "^":
                if a < 0 && b.rounded() != b { return try Pair(a, 0).power(Pair(b, 0)).result() }
                n = pow(a, b)
            default: throw OperationError.parsingError("Unknown operator \(op)")
            }
            guard n.isFinite else { throw OperationError.invalidValue("The expression must have a finite result") }
            return .number(n)
        }
        let a = try Pair(lhs), b = try Pair(rhs)
        switch op {
        case "+": return try Pair(a.x + b.x, a.y + b.y).result()
        case "-": return try Pair(a.x - b.x, a.y - b.y).result()
        case "*": return try a.times(b).result()
        case "/": return try a.divided(by: b).result()
        case "^": return try a.power(b).result()
        default: throw OperationError.invalidValue("This operator requires real numbers")
        }
    }

    /// Accept an already evaluated complex value, for example in
    /// "complex 3 4 | abs". Never evaluate a plain command argument as code.
    static func complexCall(_ name: String, arguments: [OperationResult]) throws -> OperationResult? {
        guard arguments.contains(where: \.isComplex) else { return nil }
        let values = try arguments.map { arg -> OperationResult in
            if case .string(let token) = arg { return .number(try Calculation.number(token)) }
            return arg
        }
        if name == "abs", values.count == 1 {
            let a = try Pair(values[0])
            return try OperationResult.number(hypot(a.x, a.y)).checked()
        }
        if name == "sum" || name == "product" {
            return try values.reduce(.number(name == "sum" ? 0 : 1)) {
                try binary(name == "sum" ? "+" : "*", $0, $1)
            }
        }
        let symbols: [String: Character] = ["add": "+", "subtract": "-", "multiply": "*", "divide": "/", "power": "^"]
        guard let symbol = symbols[name] else {
            throw OperationError.invalidValue("\(name) does not accept a complex number")
        }
        guard values.count == 2 else { throw OperationError.invalidArgumentCount(expected: 2, got: values.count) }
        return try binary(symbol, values[0], values[1])
    }

    private struct Pair {
        let x: Double
        let y: Double

        init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        init(_ value: OperationResult) throws {
            if case .complex(let a, let b) = value { self.init(a, b) }
            else if let n = value.scalar { self.init(n, 0) }
            else { throw OperationError.invalidValue("A number is required") }
        }

        func result() throws -> OperationResult {
            try OperationResult.complex(real: x, imaginary: y).checked()
        }

        func times(_ b: Pair) -> Pair {
            Pair(x * b.x - y * b.y, x * b.y + y * b.x)
        }

        func divided(by b: Pair) throws -> Pair {
            // Normalize first. Squaring the denominator directly can
            // overflow or underflow even when the quotient is close to 1.
            let scale = max(abs(b.x), abs(b.y))
            guard scale > 0 else { throw OperationError.divisionByZero }
            let c = b.x / scale, d = b.y / scale, divisor = c * c + d * d
            let real = x / scale / divisor, imaginary = y / scale / divisor
            return Pair(real * c + imaginary * d, imaginary * c - real * d)
        }

        func power(_ exponent: Pair) throws -> Pair {
            if exponent.x == 0 && exponent.y == 0 { return Pair(1, 0) }
            if x == 0 && y == 0 {
                guard exponent.x > 0, exponent.y == 0 else { throw OperationError.divisionByZero }
                return Pair(0, 0)
            }
            // Integer powers by squaring avoid a spurious imaginary part
            // in values such as i². Bound the conversion before taking abs.
            if exponent.y == 0, abs(exponent.x) <= 1024, var n = Int(exactly: abs(exponent.x)) {
                var factor = exponent.x < 0 ? try Pair(1, 0).divided(by: self) : self
                var value = Pair(1, 0)
                while n > 0 {
                    if n & 1 == 1 { value = value.times(factor) }
                    n >>= 1
                    if n > 0 { factor = factor.times(factor) }
                }
                return value
            }
            let length = log(hypot(x, y)), angle = atan2(y, x)
            let size = exp(exponent.x * length - exponent.y * angle)
            let phase = exponent.y * length + exponent.x * angle
            return Pair(size * cos(phase), size * sin(phase))
        }
    }
}

extension OperationResult {
    var isNumericAnswer: Bool { scalar != nil || isComplex }

    var isComplex: Bool {
        if case .complex = self { return true }
        return false
    }
}
