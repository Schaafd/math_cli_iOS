import Foundation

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

    /// The keypad shows degrees in familiar notation. Editing, clipboard,
    /// notebook storage and execution still use explicit portable conversions.
    static func readout(_ input: String) -> String {
        guard input.utf8.count <= 512, !input.contains("'"), !input.contains("\""),
              input.contains("to_radians(") || input.contains("to_degrees(") else { return input }
        var text = input.hasSuffix("(") ? input : completed(input)
        let styles = [
            (#"\b(sin|cos|tan)\(to_radians\(([−+-]?(?:\d+(?:\.\d*)?|ans|pi|π))\)\)"#, "$1($2°)"),
            (#"\b(sin|cos|tan)\(to_radians\(([^()]+)\)\)"#, "$1(($2)°)"),
            (#"\b(sin|cos|tan)\(to_radians\($"#, "$1("),
            (#"\bto_degrees\((asin|acos|atan|atan2)\(([^()]*)\)\)"#, "$1°($2)"),
            (#"\bto_degrees\((asin|acos|atan|atan2)\($"#, "$1°(")
        ]
        let original = text
        for (pattern, replacement) in styles {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text == original ? input : text
    }

    static func recall(_ stored: Double?, into text: String) throws -> String {
        guard let stored else { throw OperationError.invalidValue("Memory is empty. Store a number with MS.") }
        return insert("(", into: text, continueAnswer: false) + OperationResult.number(stored).argument + ")"
    }

    static func memory(_ key: String, current: Double?, input: String, engine: OperationExecutor) throws -> Double? {
        if key == "MC" { return nil }
        guard ["MS", "M+", "M−"].contains(key) else { return current }
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = source.isEmpty ? engine.lastResult : engine.preview(completed(source))
        guard let n = value?.scalar else {
            throw OperationError.invalidValue("Enter a real number or calculate the result before storing it.")
        }
        let total = key == "MS" ? n : (current ?? 0) + (key == "M+" ? n : -n)
        guard total.isFinite else { throw OperationError.invalidValue("This number is too large for memory.") }
        return total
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
