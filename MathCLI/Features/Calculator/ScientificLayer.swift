import Foundation

/// Each layer has two rows of five keys on a phone. On wide keyboards the
/// same keys occupy two columns, keeping the numeric pad under the right hand.
enum ScientificLayer: String, CaseIterable, Identifiable {
    case primary, inverse, powers, hyperbolic, statistics, counting, constants, memory
    var id: Self { self }

    func advanced(by delta: Int) -> Self {
        let layers = Self.allCases
        let index = (layers.firstIndex(of: self) ?? 0) + delta % layers.count
        return layers[(index + layers.count) % layers.count]
    }

    var title: String {
        switch self {
        case .primary: "1st"
        case .inverse: "2nd"
        case .powers: "Powers"
        case .hyperbolic: "Hyp"
        case .statistics: "Stats"
        case .counting: "Count"
        case .constants: "Const"
        case .memory: "Mem"
        }
    }

    var name: String {
        switch self {
        case .primary: "1st · Scientific"
        case .inverse: "2nd · Inverse"
        case .powers: "Powers and roots"
        case .hyperbolic: "Hyperbolic"
        case .statistics: "Statistics"
        case .counting: "Counting and integers"
        case .constants: "Constants"
        case .memory: "Memory and rounding"
        }
    }

    var keys: [String] {
        switch self {
        case .primary: ["sin", "cos", "tan", "log₁₀", "ln", "x²", "√", "^", "π", "%"]
        case .inverse: ["asin", "acos", "atan", "atan2", ",", "1/x", "abs", "eˣ", "!", "e"]
        case .powers: ["x³", "∛", "ⁿ√", "10ˣ", "2ˣ", "EE", "logᵦ", ",", "^", "1/x"]
        case .hyperbolic: ["sinh", "cosh", "tanh", "→°", "→rad", "asinh", "acosh", "atanh", "eˣ", "ln"]
        case .statistics: ["mean", "med", "min", "max", ",", "Σ", "Π", "s", "s²", "range"]
        case .counting: ["nCr", "nPr", "!", "mod", ",", "gcd", "lcm", "fib", "ceil", "floor"]
        case .constants: ["π", "e", "τ", "φ", "√2", "√3", "ln 2", "c", "h", "Nₐ"]
        case .memory: ["MC", "MR", "M+", "M−", "MS", "round", "trunc", "ceil", "floor", ","]
        }
    }

    private static let tokens = [
        "√": "sqrt(", "∛": "cbrt(", "10ˣ": "(10^(", "2ˣ": "(2^(", "eˣ": "exp(",
        "log₁₀": "log10(", "logᵦ": "log(", "→°": "to_degrees(", "→rad": "to_radians(",
        "med": "median(", "Σ": "sum(", "Π": "product(", "s": "std_dev(", "s²": "variance(",
        "nCr": "combinations(", "nPr": "permutations(", "fib": "fibonacci(",
        "τ": "tau", "φ": "golden_ratio", "√2": "sqrt2", "√3": "sqrt3", "ln 2": "ln2",
        "c": "speed_of_light", "h": "planck", "Nₐ": "avogadro"
    ]

    /// Keep angle conversion explicit in the draft. The shared terminal,
    /// keyboard and notebook languages always interpret bare trig in radians.
    static func token(_ key: String, degrees: Bool) -> String {
        if degrees {
            if ["sin", "cos", "tan"].contains(key) { return key + "(to_radians(" }
            if ["asin", "acos", "atan", "atan2"].contains(key) { return "to_degrees(" + key + "(" }
        }
        if let token = tokens[key] { return token }
        if let operation = OperationRegistry.shared.getOperation(name: key), !operation.arguments.isEmpty {
            return key + "("
        }
        return key
    }

    static func label(_ key: String) -> String {
        let names = [
            "sin": "Sine", "cos": "Cosine", "tan": "Tangent",
            "asin": "Inverse sine", "acos": "Inverse cosine", "atan": "Inverse tangent",
            "atan2": "Two argument inverse tangent, y then x",
            "sinh": "Hyperbolic sine", "cosh": "Hyperbolic cosine", "tanh": "Hyperbolic tangent",
            "asinh": "Inverse hyperbolic sine", "acosh": "Inverse hyperbolic cosine",
            "atanh": "Inverse hyperbolic tangent", "ln": "Natural logarithm", "log₁₀": "Base 10 logarithm",
            "logᵦ": "Logarithm, number then base", "x³": "Cube", "∛": "Cube root",
            "ⁿ√": "Nth root of previous value", "10ˣ": "Power of ten", "2ˣ": "Power of two",
            "1/x": "Reciprocal", "EE": "Times ten to the power", "eˣ": "Exponential",
            "→°": "Radians to degrees", "→rad": "Degrees to radians", "med": "Median", "Σ": "Sum",
            "Π": "Product", "s": "Sample standard deviation", "s²": "Sample variance",
            "nCr": "Combinations", "nPr": "Permutations", "gcd": "Greatest common divisor",
            "lcm": "Least common multiple", "fib": "Fibonacci", "mod": "Modulo", "abs": "Absolute value",
            "τ": "Tau", "φ": "Golden ratio", "e": "Euler’s number", "c": "Speed of light",
            "h": "Planck constant", "Nₐ": "Avogadro constant", "MC": "Clear memory",
            "MR": "Recall memory", "M+": "Add to memory", "M−": "Subtract from memory", "MS": "Store in memory"
        ]
        return names[key] ?? key
    }
}
