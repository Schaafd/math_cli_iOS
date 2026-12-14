import Foundation

/// A standalone display equation. A draft, a graph definition or an imported
/// notebook can contain arbitrary text. Formatting must never run that text,
/// round a number, substitute today's variables or expose a hidden answer.
struct LaTeXEquation: Sendable {
    let source: String
    let description: String
    let literal: String?

    init(_ row: SharedCalculation, answers: Bool = true) {
        let input = row.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = answers ? row.answer : nil
        let parts = input.components(separatedBy: "=")
        let assigned = parts.count == 2 ? parts.last?.trimmingCharacters(in: .whitespaces) : nil
        let result = answer == assigned ? nil : answer
        let hasRelation = input.contains("=")
        description = input + (result.map { (hasRelation ? " → " : " = ") + $0 } ?? "")
        let expression = Self.convert(input, allowMathInput: row.answer == nil)
        let value = result.flatMap { Self.convert($0, allowMathInput: false) }
        guard let expression, result == nil || value != nil else {
            literal = description
            source = Self.escaped(description)
            return
        }
        literal = nil
        source = expression + (value.map { (hasRelation ? " \\Rightarrow " : " = ") + $0 } ?? "")
    }

    private init(literal: String) {
        self.literal = literal
        self.description = literal
        self.source = Self.escaped(literal)
    }

    var asLiteral: Self { literal == nil ? Self(literal: description) : self }

    // For document export, unsupported expressions are inert text. Escape
    // individual characters once so that generated commands cannot be escaped
    // again. Do not use \verb, a comment or a delimiter chosen by the input.
    private static func escaped(_ text: String) -> String {
        let special: [Unicode.Scalar: String] = ["\\": "\\textbackslash{}", "^": "\\textasciicircum{}",
                                          "~": "\\textasciitilde{}", "\n": "\\enspace "]
        let value = text.unicodeScalars.map { ch -> String in
            if let command = special[ch] { return command }
            if "&%$#_{}".unicodeScalars.contains(ch) { return "\\" + String(ch) }
            return ch.properties.isWhitespace || ch.properties.generalCategory == .control ? " " : String(ch)
        }.joined()
        return "\\text{" + value + "}"
    }

    private static func convert(_ text: String, allowMathInput: Bool) -> String? {
        guard !text.isEmpty, text.utf8.count <= 2048 else { return nil }
        if text.contains("\\") || (text.hasPrefix("$") && text.hasSuffix("$") && text.count > 2)
            || text.contains("_{") || text.contains("^{") {
            return allowMathInput ? MathInput.checked(text) : nil
        }
        guard !text.contains("\n") else { return nil }
        if text.contains("'") || text.contains("\"") {
            // These calculator commands accept a quoted formula of x. Reject
            // filenames, script bodies and other quoted data as literal text.
            guard let command = text.split(whereSeparator: \.isWhitespace).first,
                  ["integrate", "integrate_symbolic", "derivative", "derivative2", "partial", "limit"].contains(command)
            else { return nil }
        }
        let value = EquationFormat.latex.expandPowers(text).replacingOccurrences(of: "πx", with: "π*x")
        let sides = value.components(separatedBy: "=")
        guard sides.count <= 2 else { return nil }
        var result: [String] = []
        for side in sides {
            let item = side.trimmingCharacters(in: .whitespaces)
            guard let body = FormulaPrint.expression(item) else { return nil }
            result.append(body)
        }
        return result.joined(separator: " = ")
    }

    static func copySource(_ rows: [Self]) -> String {
        guard rows.count != 1 else { return rows[0].source }
        return "\\begin{gathered}\n" + rows.map(\.source).joined(separator: " \\\\\n") + "\n\\end{gathered}"
    }

    static func document(_ rows: [Self]) -> String {
        // Scale oversized rows only. Separate displays allow TeX to paginate
        // long histories between calculations, never across a fraction.
        let body = rows.map { "\\equationrow{" + $0.source + "}" }.joined(separator: "\n\n")
        return #"""
        \documentclass[12pt]{article}
        \usepackage{amsmath,amssymb,graphicx}
        \usepackage[margin=1in]{geometry}
        \setlength{\parindent}{0pt}
        \newsavebox{\equationbox}
        \newcommand{\equationrow}[1]{%
          \sbox{\equationbox}{$\displaystyle #1$}%
          \par\bigskip\noindent\makebox[\linewidth]{%
            \ifdim\wd\equationbox>\linewidth
              \resizebox{\linewidth}{!}{\usebox{\equationbox}}%
            \else\usebox{\equationbox}\fi}\par\bigskip}
        \begin{document}
        \#(body)
        \end{document}
        """# + "\n"
    }
}

/// Only an explicit math fragment in a draft can opt into LaTeX syntax.
/// There is no TeX interpreter. Keep the same small vocabulary when the
/// fragment travels to a .tex file that somebody might compile elsewhere.
private enum MathInput {
    static let commands: Set<String> = Set("""
        frac dfrac tfrac sqrt binom overline underline hat bar vec dot ddot overrightarrow
        sum prod int iint iiint oint infty lim partial nabla sin cos tan cot sec csc sinh cosh tanh
        arcsin arccos arctan log ln exp min max det gcd mod bmod times cdot div circ le ge leq geq
        neq ne approx sim simeq equiv propto pm mp to rightarrow Rightarrow leftarrow Leftrightarrow
        alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi
        pi varpi rho sigma tau upsilon phi varphi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma
        Upsilon Phi Psi Omega left right langle rangle lvert rvert vert Vert lceil rceil lfloor rfloor
        quad qquad mathrm mathbf mathit mathcal mathbb operatorname text ldots cdots forall exists
        in notin subset subseteq cup cap emptyset angle
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    // Only inline AMS environments. Enclosing documents, macros, alignments
    // outside a named environment and arbitrary file operations stay literal.
    static let environments = ["bmatrix", "pmatrix", "matrix", "vmatrix", "gathered", "aligned", "cases"]

    static func checked(_ raw: String) -> String? {
        var text = raw
        for (open, close) in [("\\[", "\\]"), ("\\(", "\\)"), ("$$", "$$"), ("$", "$")]
        where text.hasPrefix(open) && text.hasSuffix(close) && text.count > open.count + close.count {
            text = String(text.dropFirst(open.count).dropLast(close.count))
            break
        }
        text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.utf8.count <= 1024, !text.contains("^^"), !text.contains("__"),
              !text.contains("//") else { return nil }
        var input = text[...], depth = 0, count = 0
        var groups: [(name: String, depth: Int, columns: Int, rows: Int)] = []
        while let c = input.popFirst() {
            if c == "\\" {
                count += 1
                guard count <= 80, let first = input.first else { return nil }
                if ",:;! {}|%_&".contains(first) { input.removeFirst(); continue }
                if first == "\\" {
                    guard var group = groups.popLast(), group.depth == depth, group.rows < 20 else { return nil }
                    input.removeFirst()
                    group.columns = 1
                    group.rows += 1
                    groups.append(group)
                    continue
                }
                let word = input.prefix { $0.isASCII && $0.isLetter }
                input = input.dropFirst(word.count)
                if word == "begin" || word == "end" {
                    guard let env = environments.first(where: { input.hasPrefix("{" + $0 + "}") }) else { return nil }
                    input = input.dropFirst(env.count + 2)
                    if word == "begin" {
                        guard groups.count < 3 else { return nil }
                        groups.append((env, depth, 1, 1))
                    } else {
                        guard let group = groups.popLast(), group.name == env, group.depth == depth else { return nil }
                    }
                } else if !commands.contains(String(word)) { return nil }
            } else if c == "&" {
                guard var group = groups.popLast(), group.depth == depth, group.name != "gathered",
                      group.columns < (group.name == "cases" ? 2 : 10) else { return nil }
                group.columns += 1
                groups.append(group)
            } else if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                guard depth >= (groups.last?.depth ?? 0) else { return nil }
            } else if c == "^" || c == "_" {
                // SwiftMath tolerates some incomplete scripts that a TeX
                // editor cannot compile, for example a draft ending in "^".
                let tail = input.drop(while: \.isWhitespace)
                guard let next = tail.first, !"^_}&".contains(next),
                      !tail.hasPrefix("\\end"), !tail.hasPrefix("\\\\") else { return nil }
            } else if !c.isASCII || !(c.isLetter || c.isNumber || " .,+-*/=()[]:|<>!".contains(c)) { return nil }
            guard (0...16).contains(depth) else { return nil }
        }
        return depth == 0 && groups.isEmpty ? text : nil
    }
}

/// Map the existing parser's tree into math mode. Higher binding strengths
/// require parentheses around lower ones. A fraction or exponent already
/// groups its contents, so (1 + sqrt(5)) / 2 needs no visible parentheses.
private struct FormulaPrint {
    private struct Piece {
        let text: String
        let strength: Int
        init(_ text: String, _ strength: Int = 100) { self.text = text; self.strength = strength }
        func grouped(_ minimum: Int) -> String {
            strength < minimum ? "\\left(" + text + "\\right)" : text
        }
    }

    private var numbers: ArraySlice<String>

    static func expression(_ text: String) -> String? {
        // Match OperationExecutor.step: a known command can start with
        // a signed argument ("sin -2"), while "sin (x + 2)" is a formula.
        var value = text
        if let words = try? CommandText.split(text), words.count >= 2, words.count <= 48,
           let name = words.first, prefixCommands.contains(name), !words[1].hasPrefix("(") {
            value = name + "(" + words.dropFirst().joined(separator: ",") + ")"
        }
        guard let parsed = try? Formula.forDisplay(value) else { return nil }
        var printer = Self(numbers: parsed.numbers[...])
        return printer.printed(parsed.expression, depth: 0)?.text
    }

    private static let prefixCommands: Set<String> = [
        "add", "subtract", "divide", "multiply", "power", "sqrt", "cbrt", "abs", "exp", "factorial",
        "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "log", "ln", "log10",
        "ceil", "floor", "min", "max", "mean", "median", "sum", "product", "variance", "std_dev",
        "combinations", "permutations", "mod", "gcd", "lcm", "integrate", "derivative", "derivative2",
        "integrate_symbolic", "partial", "limit"
    ]

    private static let symbols = [
        "pi": "\\pi", "π": "\\pi", "tau": "\\tau", "τ": "\\tau", "θ": "\\theta", "theta": "\\theta", "φ": "\\phi",
        "α": "\\alpha", "β": "\\beta", "γ": "\\gamma", "δ": "\\delta", "ε": "\\epsilon",
        "ζ": "\\zeta", "η": "\\eta", "ι": "\\iota", "κ": "\\kappa", "λ": "\\lambda",
        "μ": "\\mu", "ν": "\\nu", "ξ": "\\xi", "ρ": "\\rho", "σ": "\\sigma", "υ": "\\upsilon",
        "χ": "\\chi", "ψ": "\\psi", "ω": "\\omega", "Γ": "\\Gamma", "Δ": "\\Delta",
        "Θ": "\\Theta", "Λ": "\\Lambda", "Ξ": "\\Xi", "Π": "\\Pi", "Σ": "\\Sigma",
        "Φ": "\\Phi", "Ψ": "\\Psi", "Ω": "\\Omega",
        "golden_ratio": "\\varphi", "sqrt2": "\\sqrt{2}", "sqrt3": "\\sqrt{3}",
        "ln2": "\\ln 2", "ln10": "\\ln 10", "ans": "\\mathrm{ans}", "$ans": "\\mathrm{ans}", "$": "\\mathrm{ans}"
    ]

    private static func name(_ value: String, function: Bool = false) -> String? {
        if let symbol = symbols[value], !function { return symbol }
        let normalized = value.precomposedStringWithCompatibilityMapping
        if normalized.count == 1, let symbol = symbols[normalized] { return symbol }
        if normalized.count == 1, normalized.first?.isASCII == true, normalized.first?.isLetter == true {
            return normalized
        }
        let word = value.hasPrefix("$") ? String(value.dropFirst()) : value
        guard !word.isEmpty, word.utf8.count <= 80,
              word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        if word.count == 1, word != "_" { return word }
        let safe = word.replacingOccurrences(of: "_", with: "\\_")
        return (function ? "\\operatorname{" : "\\mathrm{") + safe + "}"
    }

    private mutating func printed(_ node: Formula, depth: Int) -> Piece? {
        guard depth <= 32 else { return nil }
        switch node {
        case .number, .imaginary:
            guard let literal = numbers.popFirst() else { return nil }
            let pieces = literal.filter { $0 != "_" }.split(whereSeparator: { $0 == "e" || $0 == "E" })
            var text = String(pieces[0])
            if pieces.count == 2 { text += " \\times 10^{" + pieces[1] + "}" }
            if case .imaginary = node { text += "\\,\\mathrm{i}" }
            return Piece(text, pieces.count == 2 ? 20 : 100)
        case .name(let value):
            guard let name = Self.name(value) else { return nil }
            return Piece(name)
        case .unary(let op, let inner):
            guard let item = printed(inner, depth: depth + 1) else { return nil }
            switch op {
            case "√": return Piece("\\sqrt{" + item.text + "}")
            case "!": return Piece(item.grouped(51) + "!", 50)
            default: return Piece(String(op) + item.grouped(30), 30)
            }
        case .binary(let op, let left, let right):
            guard let lhs = printed(left, depth: depth + 1), let rhs = printed(right, depth: depth + 1) else { return nil }
            return Self.binary(op, lhs, rhs)
        case .call(let name, let items):
            var arguments: [Piece] = []
            for term in items {
                guard let argument = printed(term, depth: depth + 1) else { return nil }
                arguments.append(argument)
            }
            return Self.call(name, arguments)
        case .list(let items):
            var rows: [String] = []
            if case .list(let first) = items.first {
                guard !first.isEmpty, first.count <= 10, items.count <= 10 else { return nil }
                for caseItem in items {
                    guard case let .list(row) = caseItem, row.count == first.count else { return nil }
                    var columns: [String] = []
                    for item in row {
                        guard let column = printed(item, depth: depth + 2) else { return nil }
                        columns.append(column.text)
                    }
                    rows.append(columns.joined(separator: " & "))
                }
                return Piece("\\begin{bmatrix}" + rows.joined(separator: " \\\\ ") + "\\end{bmatrix}")
            }
            for item in items {
                guard let entry = printed(item, depth: depth + 1) else { return nil }
                rows.append(entry.text)
            }
            return Piece("\\left[" + rows.joined(separator: ", ") + "\\right]")
        }
    }

    private static func binary(_ op: Character, _ lhs: Piece, _ rhs: Piece) -> Piece {
        if op == "/" { return Piece("\\frac{" + lhs.text + "}{" + rhs.text + "}", 40) }
        if op == "^" { return Piece(lhs.grouped(41) + "^{" + rhs.text + "}", 40) }
        let strength = op == "+" || op == "-" ? 10 : 20
        let middle = op == "*" ? "\\times" : (op == "%" ? "\\bmod" : String(op))
        return Piece(lhs.grouped(strength) + " " + middle + " " + rhs.grouped(strength + 1), strength)
    }

    private static func call(_ name: String, _ args: [Piece]) -> Piece? {
        if args.count == 2 {
            let operators: [String: Character] = ["add": "+", "subtract": "-", "multiply": "*",
                                                  "divide": "/", "power": "^", "mod": "%"]
            if let op = operators[name] { return binary(op, args[0], args[1]) }
            if name == "combinations" { return Piece("\\binom{" + args[0].text + "}{" + args[1].text + "}") }
            if name == "log" { return Piece("\\log_{" + args[1].text + "}\\left(" + args[0].text + "\\right)") }
        }
        if args.count == 1 {
            let x = args[0].text
            switch name {
            case "sqrt": return Piece("\\sqrt{" + x + "}")
            case "cbrt": return Piece("\\sqrt[3]{" + x + "}")
            case "abs": return Piece("\\left|" + x + "\\right|")
            case "factorial": return Piece(args[0].grouped(51) + "!", 50)
            case "ceil": return Piece("\\left\\lceil " + x + "\\right\\rceil")
            case "floor": return Piece("\\left\\lfloor " + x + "\\right\\rfloor")
            case "log10": return Piece("\\log_{10}\\left(" + x + "\\right)")
            case "to_radians": return Piece(args[0].grouped(41) + "^{\\circ}", 40)
            default: break
            }
        }
        if args.count == 2 {
            let x = args[1].text
            let inner = args[0].grouped(20)
            switch name {
            case "integrate_symbolic": return Piece("\\int " + inner + "\\,\\mathrm{d}" + x, 20)
            case "partial": return Piece("\\frac{\\partial}{\\partial " + x + "}" + inner, 20)
            case "derivative": return Piece("\\frac{\\mathrm{d}}{\\mathrm{d}" + x + "}" + inner, 20)
            case "derivative2": return Piece("\\frac{\\mathrm{d}^{2}}{\\mathrm{d}" + x + "^{2}}" + inner, 20)
            default: break
            }
        }
        if (name == "derivative" || name == "derivative2"), args.count == 3 {
            let order = name == "derivative2" ? "^{2}" : ""
            let differential = "\\frac{\\mathrm{d}" + order + "}{\\mathrm{d}x" + order + "}"
            let body = args[0].grouped(21) + "\\,x^{" + args[1].text + "}"
            return Piece("\\left." + differential + "\\left(" + body + "\\right)\\right|_{x=" + args[2].text + "}")
        }
        if name == "integrate", args.count == 3 {
            return Piece("\\int_{" + args[1].text + "}^{" + args[2].text + "} "
                         + args[0].grouped(20) + "\\,\\mathrm{d}x", 20)
        }
        if name == "limit", args.count == 3 {
            let numeric = Double(args[1].text) != nil
            let variable = numeric ? "x" : args[1].text
            let subject = numeric ? args[0].grouped(21) + "\\,x^{" + args[1].text + "}" : args[0].grouped(20)
            return Piece("\\lim_{" + variable + "\\to " + args[2].text + "} " + subject, 20)
        }
        if name == "integrate", args.count == 4 {
            return Piece("\\int_{" + args[2].text + "}^{" + args[3].text + "} "
                         + args[0].grouped(21) + "\\,x^{" + args[1].text + "}\\,\\mathrm{d}x", 20)
        }
        let standard: Set<String> = ["sin", "cos", "tan", "sinh", "cosh", "tanh", "exp", "ln", "log", "min", "max", "gcd"]
        let inverse = ["asin": "\\arcsin", "acos": "\\arccos", "atan": "\\arctan"]
        guard let title = standard.contains(name) ? "\\" + name : inverse[name] ?? Self.name(name, function: true) else { return nil }
        return Piece(title + "\\left(" + args.map(\.text).joined(separator: ", ") + "\\right)")
    }
}
