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
        pattern: #"'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|[\w$]+|[ \t]+|\*\*|//|<=|>=|!=|."#,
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

    private func literal(_ text: String) -> String {
        let escapes: [Character: String] = ["\\": "\\textbackslash{}", "~": "\\textasciitilde{}", "^": "\\textasciicircum{}"]
        let body = text.map { ch in
            escapes[ch] ?? ("&%$#_{}".contains(ch) ? "\\" + String(ch) : String(ch))
        }.joined()
        return "\\text{" + body + "}"
    }

    private func clean(_ text: String) -> String {
        var result = ""
        for ch in text.unicodeScalars {
            if ch != "\n" && ch != "\t" && ch.properties.generalCategory == .control {
                result.append("�")
            } else { result.unicodeScalars.append(ch) }
        }
        return result
    }

    func equation(_ source: String, answer: String? = nil) -> String {
        var result = expression(clean(source))
        if let answer {
            let value = tex ? escaped(clean(answer)) : clean(answer)
            if !result.contains("=") { result += " = " + value }
            else if result.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) != value {
                result += (tex ? " \\Rightarrow " : "  →  ") + value
            }
        }
        return self == .markdown ? "$" + result + "$" : result
    }

    private func expression(_ source: String) -> String {
        guard self != .plain, let regex = Self.tokens else { return source }
        if source.range(of: #"^(?:save_|load_|export_|import_|run_script\b|script\b)"#,
                        options: .regularExpression) != nil {
            return tex ? literal(source) : source
        }
        let raw = source as NSString
        let parts = regex.matches(in: source, range: NSRange(location: 0, length: raw.length)).map { raw.substring(with: $0.range) }
        let powers: Set<String> = ["^", "**"]
        let functions: Set<String> = ["sin", "cos", "tan", "log", "ln", "exp", "min", "max"]
        let tokens = parts.indices.compactMap { index -> String? in
            let token = parts[index]
            if token.first == " " || token.first == "\t" {
                if index > 0 && powers.contains(parts[index - 1]) { return nil }
                if index + 1 < parts.count && powers.contains(parts[index + 1]) { return nil }
            }
            return token
        }
        var index = 0
        func next(_ offset: Int = 0) -> String { index + offset < tokens.count ? tokens[index + offset] : "" }
        func atom(_ depth: Int) -> String {
            let token = next()
            index += 1
            if tex && ["sqrt", "√"].contains(token) && next() == "(" && depth < 32 {
                index += 1
                return "\\sqrt{" + group(depth: depth + 1) + "}"
            }
            if token == "(" && depth > 0 && depth < 32 {
                return "(" + group(depth: depth + 1) + ")"
            }
            if (token.hasPrefix("'") || token.hasPrefix("\"")) && token.count >= 2 {
                return tex ? literal(token) : token
            }
            if tex && functions.contains(token) && next() == "(" && depth < 32 {
                index += 1
                return "\\" + token + "(" + group(depth: depth + 1) + ")"
            }
            let symbol = Self.notation[token] ?? token
            return tex ? escaped(symbol) : symbol
        }
        func power(_ depth: Int) -> String {
            guard index < tokens.count, next() != ")", !powers.contains(next()), depth < 32 else {
                return tex ? "\\wedge " : "^"
            }
            let sign = ["-", "+"].contains(next()) && !next(1).isEmpty ? next() : ""
            if !tex {
                let offset = sign.isEmpty ? 0 : 1
                let value = next(offset)
                if value.utf8.allSatisfy({ (48...57).contains($0) }) && !powers.contains(next(offset + 1)) {
                    index += offset + 1
                    return String((sign + value).compactMap { Self.superscripts[$0] })
                }
                return "^"
            }
            if !sign.isEmpty { index += 1 }
            var body: String
            if next() == "(" && sign.isEmpty && depth < 31 {
                index += 1
                body = group(depth: depth + 1)
                if powers.contains(next()) { body = "(" + body + ")" }
            } else {
                body = atom(depth + 1)
            }
            if powers.contains(next()) {
                index += 1
                body += power(depth + 1)
            }
            return "^{" + sign + body + "}"
        }
        func group(depth: Int) -> String {
            var text = ""
            while index < tokens.count {
                if next() == ")" && depth > 0 { index += 1; break }
                if powers.contains(next()) {
                    index += 1
                    text += power(depth)
                } else { text += atom(depth) }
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
