import Foundation

/// Sparse polynomials in one or more real variables. Powers are stored as
/// repeated, sorted names, so unlike terms can never be combined accidentally.
private struct Polynomial {
    typealias Product = [String]
    var terms: [Product: Double] = [:]

    init(_ value: Double = 0) { if value != 0 { terms[[]] = value } }

    init(_ formula: Formula) throws {
        self.init()
        switch formula {
        case .number(let c): self = Polynomial(c)
        case .name(let x): terms[[x]] = 1
        case .unary(let op, let term) where op == "+" || op == "-":
            try add(Polynomial(term), factor: op == "-" ? -1 : 1)
        case .binary(let op, let a, let b):
            let lhs = try Polynomial(a)
            let rhs = try Polynomial(b)
            switch op {
            case "+", "-":
                self = lhs
                try add(rhs, factor: op == "-" ? -1 : 1)
            case "*": self = try lhs.times(rhs)
            case "/": self = try lhs.divided(by: rhs)
            case "^":
                guard let exponent = rhs.constant, let n = Int(exactly: exponent), (0...24).contains(n) else {
                    throw OperationError.invalidValue("Use an integer polynomial power between 0 and 24")
                }
                self = Polynomial(1)
                for _ in 0..<n { self = try times(lhs) }
            default: throw Self.unsupported
            }
        default: throw Self.unsupported
        }
    }

    static var unsupported: OperationError {
        .invalidValue("Use a polynomial such as x^2 + 3*x. The phone supports a subset of symbolic math.")
    }

    var constant: Double? { terms.isEmpty ? 0 : terms[[]].flatMap { terms.count == 1 ? $0 : nil } }
    var leading: Product? { terms.keys.sorted(by: { Self.precedes($0, $1) }).first }
    private static func precedes(_ a: Product, _ b: Product) -> Bool {
        a.count == b.count ? a.lexicographicallyPrecedes(b) : a.count > b.count
    }

    private mutating func insert(_ c: Double, _ key: Product) throws {
        let coefficient = terms[key, default: 0] + c
        guard coefficient.isFinite, key.count <= 32, terms.count <= 256 else {
            throw OperationError.invalidValue("Polynomial is too large to expand")
        }
        if coefficient == 0 { terms.removeValue(forKey: key) }
        else { terms[key] = coefficient }
    }

    mutating func add(_ other: Self, factor: Double = 1) throws {
        for (powers, c) in other.terms { try insert(c * factor, powers) }
    }

    func times(_ other: Self) throws -> Self {
        guard terms.count * other.terms.count <= 4096 else { throw Self.unsupported }
        var result = Self()
        for (left, a) in terms {
            for (right, b) in other.terms { try result.insert(a * b, (left + right).sorted()) }
        }
        return result
    }

    func divided(by divisor: Self) throws -> Self {
        guard let first = divisor.leading, let coefficient = divisor.terms[first] else {
            throw OperationError.divisionByZero
        }
        var remainder = self, answer = Self(), count = 0
        while let key = remainder.leading, let value = remainder.terms[key] {
            count += 1
            guard count <= 256 else { throw Self.unsupported }
            var monomial = key
            for x in first {
                guard let index = monomial.firstIndex(of: x) else {
                    throw OperationError.invalidValue("The division leaves a non-polynomial remainder")
                }
                monomial.remove(at: index)
            }
            let multiple = value / coefficient
            try answer.insert(multiple, monomial)
            remainder.terms.removeValue(forKey: key)
            for (product, c) in divisor.terms where product != first {
                try remainder.insert(-multiple * c, (monomial + product).sorted())
            }
        }
        return answer
    }

    func derivative(_ variable: String) throws -> Self {
        var result = Self()
        for (var key, c) in terms {
            guard let i = key.firstIndex(of: variable) else { continue }
            let degree = key.filter { $0 == variable }.count
            key.remove(at: i)
            try result.insert(c * Double(degree), key)
        }
        return result
    }

    func integral(_ variable: String) throws -> Self {
        var result = Self()
        for (key, c) in terms {
            let n = key.filter { $0 == variable }.count + 1
            try result.insert(c / Double(n), (key + [variable]).sorted())
        }
        return result
    }

    func value(_ variable: String, at x: Double) throws -> Double {
        var result = 0.0
        for (key, c) in terms {
            guard key.allSatisfy({ $0 == variable }) else { throw Self.unsupported }
            result += c * pow(x, Double(key.count))
        }
        return result
    }

    /// Split real quadratic roots and exact integer roots of larger polynomials.
    func factored() throws -> String {
        guard let variable = leading?.first else { return text }
        guard terms.keys.allSatisfy({ $0.allSatisfy { $0 == variable } }) else { throw Self.unsupported }
        var termsLeft = self
        var factors = [String]()
        while let highest = termsLeft.leading, highest.count > 1 {
            let c = termsLeft.terms[[]] ?? 0
            var roots: [Double] = []
            if highest.count == 2, let a = termsLeft.terms[highest] {
                let b = termsLeft.terms[[variable]] ?? 0
                let disc = b*b - 4*a*c
                if disc >= 0 {
                    let root1 = (-b + sqrt(disc)) / (2 * a), root2 = (-b - sqrt(disc)) / (2 * a)
                    if root1.rounded() == root1 && root2.rounded() == root2 { roots = [root1, root2] }
                }
            } else if c == 0 { roots = [0] }
            else if let n = Int(exactly: abs(c)), n <= 1_000_000 {
                for i in 1...max(1, Int(sqrt(Double(n)))) where n % i == 0 {
                    roots.append(contentsOf: [Double(i), -Double(i), Double(n/i), -Double(n/i)])
                }
            }
            var found = false
            for root in roots {
                var factor = Self(-root)
                factor.terms[[variable]] = 1
                if let quotient = try? termsLeft.divided(by: factor) {
                    factors.append("(\(factor.text))")
                    termsLeft = quotient
                    found = true
                    break
                }
            }
            if !found { break }
        }
        if factors.isEmpty { return text }
        factors.append("(\(termsLeft.text))")
        return factors.joined(separator: "*")
    }

    var text: String {
        var output = ""
        for key in terms.keys.sorted(by: { Self.precedes($0, $1) }) {
            guard let coefficient = terms[key], coefficient != 0 else { continue }
            if !output.isEmpty { output += coefficient < 0 ? " - " : " + " }
            else if coefficient < 0 { output += "-" }
            let counts = Dictionary(grouping: key, by: { $0 }).mapValues(\.count)
            let symbols = counts.keys.sorted().map { name in
                let n = counts[name] ?? 1
                return n == 1 ? name : "\(name)**\(n)"
            }.joined(separator: "*")
            let magnitude = abs(coefficient)
            if symbols.isEmpty { output += OperationResult.format(magnitude); continue }
            if magnitude == 1 { output += symbols; continue }
            if let denominator = (2...120).first(where: { (magnitude * Double($0)).rounded() == magnitude * Double($0) }),
               magnitude.rounded() != magnitude {
                let numerator = magnitude * Double(denominator)
                output += (numerator == 1 ? "" : OperationResult.format(numerator) + "*") + symbols + "/\(denominator)"
            } else { output += OperationResult.format(magnitude) + "*" + symbols }
        }
        return output.isEmpty ? "0" : output
    }
}

enum Algebra {
    static func register(in registry: OperationRegistry) {
        for name in ["expand", "factor", "simplify"] {
            registry.register(name, ["expression"], .calculus) { args in
                let p = try Polynomial(Formula.parse(String(describing: args[0])))
                return .string(try name == "factor" ? p.factored() : p.text)
            }
        }
    }

    static func calculate(_ name: String, _ args: [String], using engine: OperationExecutor) throws -> OperationResult? {
        guard let first = args.first else { return nil }
        if name == "integrate" && args.count == 3 {
            let formula = try Formula.parse(first)
            let lo = try Calculation.number(args[1]), hi = try Calculation.number(args[2])
            if let integral = try? Polynomial(formula).integral("x") {
                return .number(try integral.value("x", at: hi) - integral.value("x", at: lo))
            }
            return .number(try integrate(lo, hi) { try engine.numeric(formula, bindings: ["x": $0]) })
        }
        guard args.count >= 2, CommandText.valid(args[1]) else { return nil }
        let variable = args[1]
        switch name {
        case "limit" where args.count == 3:
            let formula = try Formula.parse(first)
            let x = try Calculation.number(args[2])
            func evaluate(_ n: Double) throws -> Double { try engine.numeric(formula, bindings: [variable: n]) }
            let h = max(1, abs(x)) * 1e-6
            let left = try evaluate(x - h), right = try evaluate(x + h)
            let nearLeft = try evaluate(x - h / 2), nearRight = try evaluate(x + h / 2)
            let a = 2 * nearLeft - left, b = 2 * nearRight - right
            guard abs(a - b) < max(1, abs(a)) * 1e-7 else {
                throw OperationError.invalidValue("No common finite limit from the two sides")
            }
            if let exact = try? evaluate(x), abs(exact - a) < max(1, abs(a)) * 1e-7 { return .number(exact) }
            return .number((4 * (nearLeft + nearRight) - (left + right)) / 6)
        case "taylor" where args.count == 4:
            return .string(try taylor(Formula.parse(first), variable: variable,
                                      center: Calculation.number(args[2]), order: Calculation.integer(args[3])))
        case "derivative", "derivative2", "partial", "gradient", "laplacian", "integrate_symbolic":
            let variables = Array(args.dropFirst())
            guard variables.allSatisfy({ CommandText.valid($0) }), variables.count <= 16 else { throw Polynomial.unsupported }
            if ["derivative", "derivative2", "integrate_symbolic"].contains(name), variables.count != 1 {
                throw OperationError.invalidArgumentCount(expected: 2, got: args.count)
            }
            let formula = try Formula.parse(first)
            if case .call(let fun, let input) = formula, input.count == 1,
               case .name(let x) = input[0], x == variable {
                let forms: [String: [String]] = [
                    "sin": ["cos(\(x))", "-sin(\(x))", "-cos(\(x))"],
                    "cos": ["-sin(\(x))", "-cos(\(x))", "sin(\(x))"],
                    "exp": Array(repeating: "exp(\(x))", count: 3),
                    "log": ["1/\(x)", "-1/\(x)**2", "\(x)*log(\(x)) - \(x)"]
                ]
                if let forms = forms[fun], ["derivative", "derivative2", "integrate_symbolic"].contains(name) {
                    return .string(forms[name == "integrate_symbolic" ? 2 : (name == "derivative2" ? 1 : 0)])
                }
            }
            let p = try Polynomial(formula)
            switch name {
            case "gradient":
                let derivatives = try variables.map { try p.derivative($0).text }
                return .string("[" + derivatives.joined(separator: ", ") + "]")
            case "laplacian":
                var sum = Polynomial()
                for v in variables { try sum.add(p.derivative(v).derivative(v)) }
                return .string(sum.text)
            case "integrate_symbolic": return .string(try p.integral(variable).text)
            case "derivative2": return .string(try p.derivative(variable).derivative(variable).text)
            default: return .string(try p.derivative(variable).text)
            }
        default: return nil
        }
    }

    private static func taylor(_ formula: Formula, variable: String, center: Double, order: Int) throws -> String {
        guard (1...20).contains(order) else { throw OperationError.invalidValue("Use an order between 1 and 20") }
        var result = Polynomial(), power = Polynomial(1), base = Polynomial(-center)
        base.terms[[variable]] = 1
        var factorial = 1.0
        var polynomial = try? Polynomial(formula)
        for i in 0..<order {
            let value: Double
            if let p = polynomial {
                value = try p.value(variable, at: center)
                polynomial = try p.derivative(variable)
            } else if case .call(let name, let args) = formula, args.count == 1, case .name(let x) = args[0], x == variable {
                let sine = [sin(center), cos(center), -sin(center), -cos(center)]
                switch name {
                case "sin": value = sine[i % 4]
                case "cos": value = sine[(i + 1) % 4]
                case "exp": value = exp(center)
                default: throw Polynomial.unsupported
                }
            } else { throw Polynomial.unsupported }
            try result.add(power, factor: value / factorial)
            factorial *= Double(i + 1)
            power = try power.times(base)
        }
        return result.text
    }

    private static func integrate(_ lo: Double, _ hi: Double,
                                  value: (Double) throws -> Double) throws -> Double {
        if lo == hi { return 0 }
        var count = 0
        func sample(_ a: Double, _ b: Double, _ fa: Double, _ fm: Double, _ fb: Double,
                    _ tolerance: Double, _ depth: Int) throws -> Double {
            count += 2
            guard depth < 32, count < 8192 else { throw OperationError.invalidValue("Integral did not converge") }
            let mid = a / 2 + b / 2
            let left = try value(a / 2 + mid / 2), right = try value(mid / 2 + b / 2)
            let coarse = (b - a) * (fa + 4 * fm + fb) / 6
            let fine = (b - a) * (fa + 4 * left + 2 * fm + 4 * right + fb) / 12
            // A square-root endpoint can keep halving a tiny local tolerance
            // long after its absolute contribution is negligible. Even 4096
            // leaves at this floor contribute under 4.1e-11 estimated error.
            if abs(fine - coarse) <= 15 * max(tolerance, 1e-14) { return fine + (fine - coarse) / 15 }
            return try sample(a, mid, fa, left, fm, tolerance / 2, depth + 1)
                + sample(mid, b, fm, right, fb, tolerance / 2, depth + 1)
        }
        return try sample(lo, hi, value(lo), value(lo / 2 + hi / 2), value(hi), 5e-11, 0)
    }
}
