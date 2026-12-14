import Foundation

nonisolated enum CurveMode: String, Codable, Identifiable, CaseIterable, Sendable {
    case cartesian = "Cartesian", polar = "Polar", parametric = "Parametric"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .cartesian: "x"
        case .polar: "θ"
        case .parametric: "t"
        }
    }
}

nonisolated struct CurveSpec: Equatable, Identifiable, Codable, Sendable {
    var id = UUID()
    var expression: String
    var mode = CurveMode.cartesian
    var secondary = ""
    var lower = 0.0
    var upper = 2 * Double.pi
    var color = 0
    var visible = true

    var definition: String {
        let equation = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .cartesian: return equation.contains("=") ? equation : "y = " + equation
        case .polar: return equation.contains("=") ? equation : "r = " + equation
        case .parametric: return "(\(equation), \(secondary))"
        }
    }

    /// Preserve a user's own axis labels and split parametric curves into
    /// separate display equations. Never repeat a label already in the input.
    var equations: [String] {
        guard mode == .parametric else { return [definition] }
        return [("x", expression), ("y", secondary)].map { axis, text in
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.contains("=") ? value : axis + "(t) = " + value
        }
    }

    var valid: Bool {
        expression.utf8.count <= 1024 && secondary.utf8.count <= 1024 && (0..<6).contains(color) &&
        lower.isFinite && upper.isFinite && lower < upper && upper - lower <= 1e9
    }
}

/// The render task receives only a real-valued expression and frozen inputs.
/// It has no access to notebook storage, files, scripts or command execution.
nonisolated struct GraphCurve: Sendable {
    let spec: CurveSpec
    private let first: ScalarTerm
    private let second: ScalarTerm?
    let parameters: Set<String>

    @MainActor
    init(_ spec: CurveSpec, a: Double = 1, b: Double = 0, engine: OperationExecutor? = nil,
         functions: FunctionRegistry? = nil) throws {
        guard spec.valid, a.isFinite, b.isFinite else {
            throw OperationError.invalidValue("Check the parameter bounds and shorten long expressions.")
        }
        let compiler = CurveCompiler(engine: engine ?? OperationExecutor(), functions: functions ?? .shared)
        let parameter = ScalarTerm { $0 }
        var scope = ["a": ScalarTerm { _ in a }, "b": ScalarTerm { _ in b }, spec.mode.symbol: parameter]
        if spec.mode == .polar { scope["theta"] = parameter; scope["t"] = parameter }
        let firstNames: [String]
        switch spec.mode {
        case .cartesian: firstNames = ["y", "f(x)"]
        case .polar: firstNames = ["r", "r(θ)", "r(t)", "r(theta)"]
        case .parametric: firstNames = ["x", "x(t)"]
        }
        first = try compiler.compile(spec.expression, names: firstNames, scope: scope)
        if spec.mode == .parametric {
            second = try compiler.compile(spec.secondary, names: ["y", "y(t)"], scope: scope)
        } else { second = nil }
        self.spec = spec
        parameters = compiler.parameters
    }

    func point(_ argument: Double) -> GraphPoint? {
        guard argument.isFinite else { return nil }
        let n = first.value(argument)
        guard n.isFinite else { return nil }
        let x: Double, y: Double
        switch spec.mode {
        case .cartesian: x = argument; y = n
        case .polar: x = n * cos(argument); y = n * sin(argument)
        case .parametric: x = n; y = second?.value(argument) ?? .nan
        }
        guard x.isFinite && y.isFinite else { return nil }
        return GraphPoint(x: x, y: y, parameter: argument)
    }
}

private nonisolated struct ScalarTerm: Sendable {
    let cost: Int
    let value: @Sendable (Double) -> Double

    init(cost: Int = 1, value: @escaping @Sendable (Double) -> Double) {
        self.cost = cost
        self.value = value
    }
}

/// Compile the calculator's Formula tree once. Resolve constants, notebook
/// values and function parameters here. A bounded expansion prevents a
/// recursive definition from doing exponential work for every screen pixel.
@MainActor
private final class CurveCompiler {
    let engine: OperationExecutor
    let functions: FunctionRegistry
    var parameters = Set<String>()
    private var stack = Set<String>()
    private var budget = 512

    init(engine: OperationExecutor, functions: FunctionRegistry) {
        self.engine = engine
        self.functions = functions
    }

    func compile(_ text: String, names: [String], scope: [String: ScalarTerm]) throws -> ScalarTerm {
        var source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = source.firstIndex(of: "=") {
            let name = source[..<separator].filter { !$0.isWhitespace }
            guard names.contains(String(name)) else {
                throw OperationError.invalidValue("Use \(names[0]) = followed by an expression.")
            }
            source = String(source[source.index(after: separator)...])
        }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OperationError.invalidValue("Enter an expression to graph.")
        }
        source = source.replacingOccurrences(of: "²", with: "^2")
            .replacingOccurrences(of: "³", with: "^3").replacingOccurrences(of: "πx", with: "π*x")
        return try term(Formula.parse(source), scope: scope, depth: 0)
    }

    private func term(_ node: Formula, scope: [String: ScalarTerm], depth: Int) throws -> ScalarTerm {
        budget -= 1
        let tooLarge = OperationError.invalidValue("Simplify this curve or use fewer nested functions.")
        guard budget >= 0, depth < 60 else { throw tooLarge }
        func read(_ child: Formula) throws -> ScalarTerm {
            try term(child, scope: scope, depth: depth + 1)
        }
        switch node {
        case .number(let n): return ScalarTerm { _ in n }
        case .name(let name):
            if let input = scope[name] {
                if stack.isEmpty && (name == "a" || name == "b") { parameters.insert(name) }
                budget -= input.cost - 1
                guard budget >= 0 else { throw tooLarge }
                return input
            }
            guard let constant = try? engine.numeric(node), constant.isFinite else {
                throw OperationError.invalidValue("Unknown value “\(name)”. Check the variable or notebook.")
            }
            return ScalarTerm { _ in constant }
        case .unary(let op, let child):
            let arg = try read(child)
            switch op {
            case "-": return ScalarTerm(cost: 1 + arg.cost) { -arg.value($0) }
            case "+": return arg
            case "√": return ScalarTerm(cost: 1 + arg.cost) { sqrt(arg.value($0)) }
            case "!": return ScalarTerm(cost: 1 + arg.cost) { x in
                let n = arg.value(x)
                guard n >= 0 && n <= 170 && n.rounded() == n else { return .nan }
                return tgamma(n + 1)
            }
            default: throw OperationError.invalidValue("Unknown operator \(op)")
            }
        case .binary(let op, let left, let right):
            return try binary(String(op), read(left), read(right))
        case .call(let name, let children):
            let args = try children.map(read)
            if let factor = scope[name], args.count == 1 {
                // x(x + 1) is the usual graph notation for x * (x + 1).
                if stack.isEmpty && (name == "a" || name == "b") { parameters.insert(name) }
                budget -= factor.cost
                guard budget >= 0 else { throw tooLarge }
                return try binary("*", factor, args[0])
            }
            if let fn = functions.getFunction(name: name) {
                guard stack.count < 10, !stack.contains(name), fn.parameters.count == args.count else {
                    throw OperationError.invalidValue("Check the arguments or recursion in \(name).")
                }
                try CommandText.validate(fn)
                stack.insert(name)
                defer { stack.remove(name) }
                var local: [String: ScalarTerm] = [:]
                for (key, value) in zip(fn.parameters, args) {
                    local[key] = value
                    local["$" + key] = value
                }
                let body: Formula
                if let expression = try? Formula.parse(fn.body) {
                    body = expression
                } else {
                    // Accept a single pure command such as "multiply $x 2".
                    // Never pass text to the command or script interpreter.
                    let words = try CommandText.split(fn.body)
                    guard let op = words.first, words.count >= 2, words.count <= 4 else {
                        throw OperationError.invalidValue("Use a real-valued formula in \(name).")
                    }
                    body = .call(op, try words.dropFirst().map(Formula.parse))
                }
                return try term(body, scope: local, depth: depth + 1)
            }
            if args.count == 1 { return try unary(name.lowercased(), args[0]) }
            if args.count == 2 { return try binary(name.lowercased(), args[0], args[1]) }
            throw OperationError.invalidValue("Check the arguments to \(name).")
        case .list, .imaginary:
            throw OperationError.invalidValue("A curve needs a real number at each point.")
        }
    }

    private func unary(_ name: String, _ arg: ScalarTerm) throws -> ScalarTerm {
        let f: @Sendable (Double) -> Double
        switch name {
        case "sin": f = { sin($0) }
        case "cos": f = { cos($0) }
        case "tan": f = { abs(cos($0)) < 1e-14 ? .nan : tan($0) }
        case "asin", "arcsin": f = { asin($0) }
        case "acos", "arccos": f = { acos($0) }
        case "atan", "arctan": f = { atan($0) }
        case "sinh": f = { sinh($0) }
        case "cosh": f = { cosh($0) }
        case "tanh": f = { tanh($0) }
        case "asinh": f = { asinh($0) }
        case "acosh": f = { acosh($0) }
        case "atanh": f = { atanh($0) }
        case "abs": f = { abs($0) }
        case "exp": f = { exp($0) }
        case "log", "ln": f = { log($0) }
        case "log10": f = { log10($0) }
        case "log2": f = { log2($0) }
        case "sqrt": f = { sqrt($0) }
        case "cbrt": f = { cbrt($0) }
        case "ceil": f = { ceil($0) }
        case "floor": f = { floor($0) }
        case "trunc": f = { trunc($0) }
        case "round": f = { $0.rounded(.toNearestOrEven) }
        case "radians", "to_radians": f = { $0 * (.pi / 180) }
        case "degrees", "to_degrees": f = { $0 * (180 / .pi) }
        default: throw OperationError.invalidValue("Check the function name and arguments for \(name).")
        }
        return ScalarTerm(cost: 1 + arg.cost) { t in
            let n = arg.value(t)
            return n.isFinite ? f(n) : .nan
        }
    }

    private func binary(_ name: String, _ lhs: ScalarTerm, _ rhs: ScalarTerm) throws -> ScalarTerm {
        let f: @Sendable (Double, Double) -> Double
        switch name {
        case "+", "add": f = { $0 + $1 }
        case "-", "subtract": f = { $0 - $1 }
        case "*", "multiply": f = { $0 * $1 }
        case "/", "divide": f = { $1 == 0 ? .nan : $0 / $1 }
        case "^", "pow", "power": f = { pow($0, $1) }
        case "%", "mod": f = { x, y in
            let r = x.truncatingRemainder(dividingBy: y)
            return r == 0 || r.sign == y.sign ? r : r + y
        }
        case "log": f = { $1 > 0 && $1 != 1 ? log($0) / log($1) : .nan }
        case "atan2": f = { atan2($0, $1) }
        case "min": f = { min($0, $1) }
        case "max": f = { max($0, $1) }
        default: throw OperationError.invalidValue("Check the function name and arguments for \(name).")
        }
        return ScalarTerm(cost: 1 + lhs.cost + rhs.cost) { t in
            let x = lhs.value(t), y = rhs.value(t)
            return x.isFinite && y.isFinite ? f(x, y) : .nan
        }
    }
}
