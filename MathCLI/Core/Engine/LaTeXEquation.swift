import Foundation

/// A standalone display equation. A draft, a graph definition or an imported
/// notebook can contain arbitrary text. Formatting must never run that text,
/// round a number, substitute today's variables or expose a hidden answer.
struct LaTeXEquation: Sendable {
    let source: String
    let description: String
    let literal: String?

    @MainActor init(_ row: SharedCalculation, answers: Bool = true) {
        let input = row.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = answers ? row.answer : nil
        let parts = input.components(separatedBy: "=")
        let assigned = parts.count == 2 ? parts.last?.trimmingCharacters(in: .whitespaces) : nil
        let result = answer == assigned ? nil : answer
        // Symbolic integration returns one antiderivative. An arrow reports
        // that saved choice without claiming it is the whole family F(x) + C.
        let operation = input.prefix { !$0.isWhitespace && $0 != "(" }
        let showsOutput = input.contains("=") || operation.lowercased() == "integrate_symbolic"
        description = input + (result.map { (showsOutput ? " → " : " = ") + $0 } ?? "")
        if let result, let expanded = FormulaPrint.factorization(input, result: result) {
            literal = nil
            source = expanded
            return
        }
        let value = result.flatMap { answer in
            // A terminal answer can show an imaginary part as 6i. In the
            // calculator grammar a numeric imaginary literal ends in j.
            let imaginary = answer.hasSuffix("i") && answer.dropLast().last?.isNumber == true
            let text = imaginary ? String(answer.dropLast()) + "j" : answer
            return Self.convert(text, allowMathInput: false) ?? Self.terminalAnswer(answer, command: input)
        }
        if !showsOutput, result == nil || value != nil,
           let conversion = FormulaPrint.conversion(input, result: value) {
            literal = nil
            source = conversion
            return
        }
        let expression = Self.convert(input, allowMathInput: row.answer == nil)
        guard let expression, result == nil || value != nil else {
            literal = description
            source = Self.escaped(description)
            return
        }
        literal = nil
        if expression == value && (input.hasPrefix("matrix ") || input.hasPrefix("complex ")) {
            source = expression
            return
        }
        source = expression + (value.map { (showsOutput ? " \\Rightarrow " : " = ") + $0 } ?? "")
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

    /// Two terminal commands use display strings in place of the Apple
    /// engine's list form. Accept only their exact data formats. Even these
    /// answers are untrusted input and never become raw TeX.
    @MainActor private static func terminalAnswer(_ value: String, command: String) -> String? {
        guard value.utf8.count <= 2048, !value.contains("\\"), !value.contains("\n") else { return nil }
        if command.hasPrefix("gradient "), value.hasPrefix("['"), value.hasSuffix("']"), !value.contains("\"") {
            let json = Data(value.replacingOccurrences(of: "'", with: "\"").utf8)
            guard let terms = try? JSONDecoder().decode([String].self, from: json), (1...16).contains(terms.count) else { return nil }
            let entries = terms.compactMap { convert($0, allowMathInput: false) }
            guard entries.count == terms.count else { return nil }
            return "\\left[" + entries.joined(separator: ", ") + "\\right]"
        }
        let prefix = "Magnitude: ", suffix = " radians"
        if command.hasPrefix("rect_to_polar "), value.hasPrefix(prefix), value.hasSuffix(suffix) {
            let pair = value.dropFirst(prefix.count).dropLast(suffix.count).components(separatedBy: ", Phase: ")
            guard pair.count == 2, pair.allSatisfy({ Double($0)?.isFinite == true }),
                  let radius = convert(pair[0], allowMathInput: false), let angle = convert(pair[1], allowMathInput: false)
            else { return nil }
            return "\\left(" + radius + ", " + angle + "\\,\\mathrm{rad}\\right)"
        }
        return nil
    }

    @MainActor private static func convert(_ text: String, allowMathInput: Bool) -> String? {
        guard !text.isEmpty, text.utf8.count <= 2048 else { return nil }
        let derivative = text.contains(where: { "'’′″".contains($0) })
            && text.range(of: #"[a-zA-Z]['’′″]+\("#, options: .regularExpression) != nil
        if derivative || text.contains("\\") || (text.hasPrefix("$") && text.hasSuffix("$") && text.count > 2)
            || text.contains("_{") || text.contains("^{") {
            return allowMathInput ? MathInput.checked(text) : nil
        }
        // A matrix answer can have newlines between its rows. Multiple
        // commands in a draft must remain entirely literal.
        if text.contains("\n") {
            guard text.hasPrefix("[[") || text.hasPrefix("[\n"),
                  (try? MatrixInput.parse(text)) != nil else { return nil }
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
private struct MathInput {
    static let commands: Set<String> = Set("""
        frac dfrac tfrac sqrt prime binom overline underline hat bar vec dot ddot overrightarrow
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
        // A prime is a superscript, not a quotation mark. SwiftMath needs
        // it written explicitly. Accept both keyboard and pasted notation.
        if text.contains(where: { "'’′″".contains($0) }) {
            var normalized = "", rest = text[...]
            while let first = rest.first {
                if "'’′″".contains(first), let base = normalized.last, base.isLetter || ")}]".contains(base) {
                    normalized += "^{"
                    while let mark = rest.first, "'’′″".contains(mark) {
                        normalized += mark == "″" ? "\\prime\\prime" : "\\prime"
                        rest.removeFirst()
                    }
                    normalized += "}"
                } else {
                    normalized.append(rest.removeFirst())
                }
            }
            text = normalized
        }
        guard !text.isEmpty, text.utf8.count <= 1024, !text.contains("^^"), !text.contains("__"),
              !text.contains("//") else { return nil }
        var parser = MathInput(input: text[...])
        return parser.sequence(depth: 0) ? text : nil
    }

    private var input: Substring
    private var commandsRead = 0
    private var environmentDepth = 0

    private mutating func consume(_ token: String) -> Bool {
        guard input.hasPrefix(token) else { return false }
        input = input.dropFirst(token.count)
        return true
    }

    // A math list ends at its own boundary. In particular, '&' and '\\'
    // separate cells only at the top level of a named matrix or alignment.
    private mutating func sequence(depth: Int, until end: String = "", environment: String? = nil) -> Bool {
        guard depth <= 16 else { return false }
        var columns = 1, rows = 1
        var upper = false, lower = false
        while let c = input.first {
            if c == " " { input.removeFirst(); continue }
            if !end.isEmpty, end != "\\right" || input.dropFirst(end.count).first?.isLetter != true,
               consume(end) { return true }
            // SwiftMath accepts a second exponent by inserting another
            // invisible base. A TeX editor would flag a double script.
            if c == "^" || c == "_" {
                guard c == "^" ? !upper : !lower else { return false }
                if c == "^" { upper = true } else { lower = true }
                input.removeFirst()
                guard atom(depth: depth, argument: true) else { return false }
                continue
            }
            upper = false
            lower = false
            if consume("&") {
                guard let environment, environment != "gathered",
                      columns < (environment == "cases" ? 2 : 10) else { return false }
                columns += 1
            } else if consume("\\\\") {
                guard environment != nil, rows < 20 else { return false }
                columns = 1
                rows += 1
            } else if !atom(depth: depth) { return false }
        }
        return end.isEmpty
    }

    private mutating func atom(depth: Int, argument: Bool = false) -> Bool {
        input = input.drop(while: { $0 == " " })
        guard let c = input.popFirst() else { return false }
        if c == "{" { return sequence(depth: depth + 1, until: "}") }
        if c != "\\" {
            return c.isASCII && (c.isLetter || c.isNumber || ".,+-*/=()[]:|<>!".contains(c))
        }
        commandsRead += 1
        guard commandsRead <= 80, let first = input.first else { return false }
        if ",:;! {}|%_&".contains(first) { input.removeFirst(); return true }
        let word = String(input.prefix { $0.isASCII && $0.isLetter })
        input = input.dropFirst(word.count)
        if word == "begin" {
            guard !argument, environmentDepth < 3,
                  let name = Self.environments.first(where: { input.hasPrefix("{" + $0 + "}") })
            else { return false }
            input = input.dropFirst(name.count + 2)
            environmentDepth += 1
            defer { environmentDepth -= 1 }
            return sequence(depth: depth + 1, until: "\\end{" + name + "}", environment: name)
        }
        guard Self.commands.contains(word) else { return false }
        // An operand can be one character, one symbol like \pi or a braced
        // group. Commands which require their own operands need braces there.
        switch word {
        case "right": return false
        case "left":
            return !argument && delimiter() && sequence(depth: depth + 1, until: "\\right") && delimiter()
        case "text", "operatorname":
            return !argument && textArgument()
        case "frac", "dfrac", "tfrac", "binom":
            return !argument && atom(depth: depth, argument: true) && atom(depth: depth, argument: true)
        case "sqrt":
            guard !argument else { return false }
            if consume("["), !sequence(depth: depth + 1, until: "]") { return false }
            return atom(depth: depth, argument: true)
        case "overline", "underline", "hat", "bar", "vec", "dot", "ddot", "overrightarrow",
             "mathrm", "mathbf", "mathit", "mathcal", "mathbb":
            return !argument && atom(depth: depth, argument: true)
        default: return true
        }
    }

    private mutating func delimiter() -> Bool {
        input = input.drop(while: { $0 == " " })
        if let c = input.first, "()[]|./<>".contains(c) { input.removeFirst(); return true }
        guard consume("\\") else { return false }
        if let c = input.first, "{}|".contains(c) { input.removeFirst(); return true }
        let word = input.prefix { $0.isASCII && $0.isLetter }
        input = input.dropFirst(word.count)
        return ["langle", "rangle", "lvert", "rvert", "vert", "Vert", "lceil", "rceil", "lfloor", "rfloor"]
            .contains(String(word))
    }

    private mutating func textArgument() -> Bool {
        guard consume("{") else { return false }
        while let c = input.popFirst() {
            if c == "}" { return true }
            if c == "\\" {
                guard let escaped = input.popFirst(), " {}%_&".contains(escaped) else { return false }
            } else if !c.isASCII || !(c.isLetter || c.isNumber || " .,+-*/=()[]:|<>!".contains(c)) {
                return false
            }
        }
        return false
    }
}

/// Map the existing parser's tree into math mode. Higher binding strengths
/// require parentheses around lower ones. A fraction or exponent already
/// groups its contents, so (1 + sqrt(5)) / 2 needs no visible parentheses.
@MainActor private struct FormulaPrint {
    private struct Piece {
        let text: String
        let strength: Int
        let variable: Bool
        init(_ text: String, _ strength: Int = 100, variable: Bool = false) {
            self.text = text
            self.strength = strength
            self.variable = variable
        }
        func grouped(_ minimum: Int) -> String {
            strength < minimum ? "\\left(" + text + "\\right)" : text
        }
    }

    private var numbers: ArraySlice<String>

    // Formatting follows the very same catalog as command execution. This
    // matters for signed arguments, e.g. trunc -3.75 versus pi - 3.75.
    private static let mathCategories: Set<OperationCategory> = [
        .basicArithmetic, .trigonometry, .advancedMath, .statistics, .complexNumbers, .matrix,
        .calculus, .numberTheory, .combinatorics, .geometry, .constants, .conversions
    ]

    private static func parsed(_ text: String) -> (expression: Formula, numbers: [String])? {
        guard let words = try? CommandText.split(text), let name = words.first else { return nil }
        let op = OperationRegistry.shared.getOperation(name: name)
        if let op, !mathCategories.contains(op.category) { return nil }
        if text.contains("'") || text.contains("\"") {
            // Quoted formula of x only. Leave filenames, script bodies
            // and arbitrary string data alone.
            guard op?.category == .calculus else { return nil }
        }
        var value = text
        let acceptsArguments = op?.arguments.isEmpty == false || op?.isVariadic == true || name == "cbrt"
        let symbolic = op?.category == .calculus && (words.count > 2 || text.contains("'") || text.contains("\""))
        if words.count > 1, acceptsArguments, !words[1].hasPrefix("(") || symbolic {
            guard words.count <= 128 else { return nil }
            var args = Array(words.dropFirst())
            if op?.category == .matrix {
                guard let values = try? MatrixInput.forDisplay(name, args) else { return nil }
                args = values
            }
            let separator = OperationExecutor.unaryExpressionCommands.contains(name) ? " " : ","
            value = name + "(" + args.joined(separator: separator) + ")"
        }
        return try? Formula.forDisplay(value)
    }

    static func expression(_ text: String) -> String? {
        guard let parsed = parsed(text) else { return nil }
        var printer = Self(numbers: parsed.numbers[...])
        return printer.printed(parsed.expression, depth: 0)?.text
    }

    /// A stored factorization maps each prime to its multiplicity. Decode
    /// just this integer shape. Arbitrary dictionaries must stay literal.
    static func factorization(_ text: String, result: String) -> String? {
        guard text.hasPrefix("prime_factors"), text.utf8.count <= 2048, result.utf8.count < 1024,
              result.hasPrefix("{"), result.hasSuffix("}"),
              let parsed = parsed(text), case .call("prime_factors", let args) = parsed.expression, args.count == 1
        else { return nil }
        var printer = Self(numbers: parsed.numbers[...])
        guard let lhs = printer.printed(args[0], depth: 0) else { return nil }
        var factors: [Int: Int] = [:]
        for entry in result.dropFirst().dropLast().split(separator: ",", omittingEmptySubsequences: false) {
            let pair = entry.components(separatedBy: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, let factor = Int(pair[0]), factor > 1, factors[factor] == nil,
                  let power = Int(pair[1]), power > 0 else { return nil }
            factors[factor] = power
        }
        let product = factors.sorted { $0.key < $1.key }.map { base, exponent in
            exponent == 1 ? String(base) : "\(base)^{\(exponent)}"
        }
        return lhs.text + " = " + product.joined(separator: " \\times ")
    }

    // Show the units on both sides and keep the exact saved answer.
    static func conversion(_ text: String, result: String?) -> String? {
        guard text.contains("_to_") || text.hasPrefix("to_"), text.utf8.count <= 2048, !text.contains("\n"),
              let parsed = parsed(text), case .call(let name, let args) = parsed.expression, args.count == 1 else { return nil }
        var printer = Self(numbers: parsed.numbers[...])
        guard let input = printer.printed(args[0], depth: 0) else { return nil }
        if name == "to_radians" {
            let degrees = input.grouped(41) + "^{\\circ}"
            return degrees + (result.map { " = " + $0 + "\\,\\mathrm{rad}" } ?? " \\to \\mathrm{rad}")
        }
        if name == "to_degrees" {
            let radians = input.grouped(20) + "\\,\\mathrm{rad}"
            return radians + (result.map { " = " + $0 + "{}^{\\circ}" } ?? " \\to {}^{\\circ}")
        }
        let units = name.components(separatedBy: "_to_")
        guard OperationRegistry.shared.getOperation(name: name)?.category == .conversions, units.count == 2,
              let from = unit(units[0]), let to = unit(units[1]) else { return nil }
        let start = input.grouped(20) + "\\," + from
        if let result { return start + " = " + result + "\\," + to }
        return start + " \\to " + to
    }

    private static func unit(_ key: String) -> String? {
        switch key {
        case "celsius": return #"{}^{\circ}\mathrm{C}"#
        case "fahrenheit": return #"{}^{\circ}\mathrm{F}"#
        case "square_feet": return #"\mathrm{ft}^{2}"#
        case "square_meters": return #"\mathrm{m}^{2}"#
        case "fluid_ounces": return #"\mathrm{fl\,oz}"#
        default:
            guard let suffix = symbolsForUnits[key] else { return nil }
            return "\\mathrm{" + suffix + "}"
        }
    }

    private static let symbolsForUnits = [
        "meters": "m", "centimeters": "cm", "kilometers": "km", "miles": "mi", "feet": "ft",
        "inches": "in", "liters": "L", "milliliters": "mL", "gallons": "gal", "quarts": "qt",
        "pounds": "lb", "kilograms": "kg", "grams": "g", "ounces": "oz", "acres": "ac",
        "kelvin": "K", "joules": "J", "kwh": "kWh", "calories": "cal", "pascal": "Pa", "bar": "bar",
        "psi": "psi", "mph": "mph", "kph": "km/h", "mps": "m/s", "years": "yr", "weeks": "wk",
        "days": "d", "hours": "h", "minutes": "min", "seconds": "s", "milliseconds": "ms",
        // The byte converters use powers of 1024.
        "bytes": "B", "kb": "KiB", "mb": "MiB", "gb": "GiB", "tb": "TiB"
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
            if case .imaginary = node { return Piece(text + "\\,\\mathrm{i}", 20) }
            return Piece(text, pieces.count == 2 ? 20 : 100)
        case .name(let value):
            guard let name = Self.name(value) else { return nil }
            if value == "ln2" || value == "ln10" { return Piece(name, 20) }
            return Piece(name, variable: CommandText.valid(value))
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

    private static func specialCall(_ name: String, _ args: [Piece]) -> Piece? {
        if args.count == 1 {
            let a = args[0]
            switch name {
            case "matrix" where a.text.hasPrefix("\\begin{bmatrix}"): return a
            case "det": return Piece("\\det\\left(" + a.text + "\\right)")
            case "inverse": return binary("^", a, Piece("-1"))
            case "transpose": return binary("^", a, Piece("\\mathrm{T}"))
            case "area_circle": return binary("*", Piece("\\pi"), binary("^", a, Piece("2")))
            case "area_square": return binary("^", a, Piece("2"))
            case "circumference": return binary("*", Piece("2\\pi"), a)
            default: break
            }
        }
        if args.count == 2 {
            let x = args[0], y = args[1]
            switch name {
            case "mmul", "matrix_multiply", "area_rectangle": return binary("*", x, y)
            case "madd": return binary("+", x, y)
            case "pythagorean", "pythagorean_side":
                let side = binary(name == "pythagorean" ? "+" : "-", binary("^", x, Piece("2")), binary("^", y, Piece("2")))
                return Piece("\\sqrt{" + side.text + "}")
            case "area_triangle": return binary("/", binary("*", x, y), Piece("2"))
            case "perimeter_rectangle": return binary("*", Piece("2"), binary("+", x, y))
            case "volume_cylinder": return binary("*", binary("*", Piece("\\pi"), binary("^", x, Piece("2"))), y)
            case "binomial": return Piece("\\binom{" + x.text + "}{" + y.text + "}")
            case "complex": return complex(x, y)
            case "magnitude", "complex_magnitude": return Piece("\\left|" + complex(x, y).text + "\\right|")
            case "conjugate", "complex_conjugate": return Piece("\\overline{" + complex(x, y).text + "}")
            case "csqrt": return Piece("\\sqrt{" + complex(x, y).text + "}")
            case "csin", "ccos", "ctan", "cexp", "clog", "complex_exp", "complex_log":
                let op = name.hasPrefix("complex_") ? String(name.suffix(3)) : String(name.dropFirst())
                return Piece("\\" + op + "\\left(" + complex(x, y).text + "\\right)")
            default: break
            }
        }
        if name == "mod_power", args.count == 3 { return binary("%", binary("^", args[0], args[1]), args[2]) }
        if name == "complex_power", args.count == 3 { return binary("^", complex(args[0], args[1]), args[2]) }
        if args.count == 4 {
            let operators: [String: Character] = ["cadd": "+", "complex_add": "+", "csub": "-", "complex_subtract": "-",
                "cmul": "*", "complex_multiply": "*", "cdiv": "/", "complex_divide": "/", "cpow": "^", "cpower": "^"]
            if let op = operators[name] {
                let a = complex(args[0], args[1]), b = complex(args[2], args[3])
                if op == "/" || op == "^" { return binary(op, a, b) }
                return binary(op, Piece(a.grouped(11)), Piece(b.grouped(11)))
            }
        }
        return nil
    }

    private static func complex(_ real: Piece, _ imaginary: Piece) -> Piece {
        let negative = imaginary.text.hasPrefix("-") && imaginary.strength == 30
        let coefficient = negative ? String(imaginary.text.dropFirst()) : imaginary.grouped(20)
        return Piece(real.grouped(10) + (negative ? " - " : " + ") + coefficient + "\\,\\mathrm{i}", 10)
    }

    private static func call(_ name: String, _ args: [Piece]) -> Piece? {
        if let formatted = specialCall(name, args) { return formatted }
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
            // Show the full operand of a differential operator. Without
            // parentheses d/dx (x × x) can be misread as (d/dx x) × x.
            let inner = args[0].grouped(name == "integrate_symbolic" ? 20 : 31)
            switch name {
            case "integrate_symbolic":
                if args[1].variable { return Piece("\\int " + inner + "\\,\\mathrm{d}" + x, 20) }
                return Piece("\\int " + args[0].grouped(21) + "\\,x^{" + x + "}\\,\\mathrm{d}x", 20)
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
            let numeric = !args[1].variable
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
