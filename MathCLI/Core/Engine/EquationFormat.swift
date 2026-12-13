import Foundation

/// A presentation transform, independent of both evaluators. It can format
/// incomplete expressions without executing a command or changing ans.
nonisolated enum EquationFormat: String, CaseIterable, Identifiable, Sendable {
    case pretty = "Typeset"
    case plain = "Original"
    case latex = "LaTeX"
    case markdown = "Markdown"
    var id: Self { self }
    private var tex: Bool { self == .latex || self == .markdown }

    private static let tokens = try? NSRegularExpression(
        pattern: #"'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|[\w$]+|\*\*|//|<=|>=|!=|."#,
        options: .dotMatchesLineSeparators)
    private static let superscripts = Dictionary(uniqueKeysWithValues: zip("0123456789+-", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻"))
    private static let notation = ["pi":"π", "tau":"τ", "sqrt":"√", "*":"×", "/":"÷", "-":"−",
                                   "**":"^", "<=":"≤", ">=":"≥", "!=":"≠"]
    private static let escapes: [Character: String] = [
        "π":"\\pi ", "τ":"\\tau ", "×":"\\times ", "÷":"\\div ", "−":"-", "≤":"\\le ",
        "≥":"\\ge ", "≠":"\\ne ", "√":"\\surd ", "\\":"\\backslash{}", "~":"\\sim ", "^":"\\wedge "
    ]

    private func escaped(_ text: String) -> String {
        text.map { char in
            if "&%$#_{}".contains(char) { return "\\" + String(char) }
            return Self.escapes[char] ?? String(char)
        }.joined()
    }

    func equation(_ source: String, answer: String? = nil) -> String {
        var result = expression(source)
        if let answer {
            let value = tex ? escaped(answer) : answer
            if !result.contains("=") { result += " = " + value }
            else if result.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) != value {
                result += (tex ? " \\Rightarrow " : "  →  ") + value
            }
        }
        return self == .markdown ? "$" + result + "$" : result
    }

    private func expression(_ source: String) -> String {
        guard self != .plain, let regex = Self.tokens else { return source }
        if ["save_", "load_", "export_", "import_", "run_script ", "script "].contains(where: source.hasPrefix) {
            return tex ? "\\text{" + escaped(source) + "}" : source
        }
        let raw = source as NSString
        let tokens = regex.matches(in: source, range: NSRange(location: 0, length: raw.length)).map { raw.substring(with: $0.range) }
        var index = 0
        func next(_ offset: Int = 0) -> String { index + offset < tokens.count ? tokens[index + offset] : "" }
        func group(depth: Int) -> String {
            var text = ""
            while index < tokens.count {
                let token = next()
                index += 1
                if token == ")" && depth > 0 { break }
                if token == "^" || token == "**" {
                    let signed = ["-", "+"].contains(next()) && !next(1).isEmpty
                    let power = next(signed ? 1 : 0)
                    let exponent = (signed ? next() : "") + power
                    if !power.isEmpty && power.utf8.allSatisfy({ (48...57).contains($0) }) &&
                        !["^", "**"].contains(next(signed ? 2 : 1)) {
                        text += tex ? "^{" + exponent + "}" : String(exponent.compactMap { Self.superscripts[$0] })
                        index += signed ? 2 : 1
                    } else if tex && power == "(" && depth < 32 {
                        index += 1
                        text += "^{" + group(depth: depth + 1) + "}"
                    } else if tex && !power.isEmpty && power != ")" && power.first?.isWhitespace != true {
                        text += "^{" + escaped(exponent) + "}"
                        index += signed ? 2 : 1
                    } else { text += "^" }
                    continue
                }
                if tex && ["sqrt", "√"].contains(token) && next() == "(" && depth < 32 {
                    index += 1
                    text += "\\sqrt{" + group(depth: depth + 1) + "}"
                } else if token == "(" && depth > 0 && depth < 32 {
                    text += "(" + group(depth: depth + 1) + ")"
                } else if (token.hasPrefix("'") || token.hasPrefix("\"")) && token.count >= 2 {
                    text += tex ? "\\text{" + escaped(token) + "}" : token
                } else if tex && ["sin","cos","tan","log","ln","exp","min","max"].contains(token) && next() == "(" {
                    text += "\\" + token
                } else {
                    let symbol = Self.notation[token] ?? token
                    text += tex ? escaped(symbol) : symbol
                }
            }
            return text
        }
        return group(depth: 0).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct SharedCalculation: Identifiable, Hashable, Sendable {
    let id: UUID
    let expression: String
    let answer: String?

    init(id: UUID = UUID(), expression: String, answer: String? = nil) {
        self.id = id
        self.expression = expression
        self.answer = answer
    }
}
