import Foundation
import Observation

/// A shortcut gets the same bounded, side-effect-free pass as a live preview,
/// with neither the current answer nor any notebook attached.
enum QuickMath {
    static let spokenExamples = [
        "15 times 8", "Sine of thirty degrees", "Three quarters of eighty", "Mean of 2, 4 and 9"
    ]

    enum Problem: LocalizedError {
        case invalid, missing
        var errorDescription: String? {
            switch self {
            case .invalid: "Try 15 times 8, sqrt(144) or mean 2 4 9. Open Math Zen for notebook variables and scripts."
            case .missing: "No matching command. Try a name like mean or a topic like trigonometry."
            }
        }
    }

    static func answer(_ source: String) throws -> String {
        guard source.utf8.count <= 256, let isolated = UserDefaults(suiteName: "MathCLI.Quick." + UUID().uuidString)
        else { throw Problem.invalid }
        let engine = OperationExecutor(variableStore: VariableStore(defaults: isolated),
                                       functionRegistry: FunctionRegistry(defaults: isolated))
        // Prefer literal calculator input, especially when this comes from
        // selected text in another app. Dictation gets the same pure evaluator.
        guard let value = engine.preview(source) ?? engine.preview(dictation(source)),
              value.description.utf8.count <= 1024 else { throw Problem.invalid }
        return value.description
    }

    private static func dictation(_ input: String) -> String {
        var text = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Keep ! even at the end of a question. It's the factorial operator.
        if text.last == "?" { text.removeLast() }
        for prefix in ["what is ", "what’s ", "what's ", "how much is ", "calculate "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        if text.last == "." { text.removeLast() }
        text = SpokenNumbers.normalize(text).replacingOccurrences(of: "negative ", with: "-")
        let number = #"([−+-]?(?:\d+(?:\.\d*)?|\.\d+))"#
        func replace(_ pattern: String, _ output: String) {
            text = text.replacingOccurrences(of: "^" + pattern + "$", with: output, options: .regularExpression)
        }
        replace(number + #"\s*(?:percent|%) of "# + number, "($1/100)*$2")
        replace(number + #"\s*(?:percent|%) off "# + number, "(1-$1/100)*$2")
        replace("(?:the )?factorial of " + number, "factorial($1)")
        replace(number + " factorial", "factorial($1)")
        for (label, divisor) in [("half|halves", 2), ("quarters?", 4)] {
            let phrase = number + " (?:" + label + ")"
            replace(phrase + " of " + number, "($1/\(divisor))*$2")
            // In "5-2 quarters" the minus belongs to the surrounding
            // expression. Wrapping it with the numerator would multiply.
            let numerator = #"(?<![\w.])(\d+(?:\.\d*)?|\.\d+)"#
            text = text.replacingOccurrences(of: numerator + " (?:" + label + #")\b"#,
                                             with: "($1/\(divisor))", options: .regularExpression)
        }
        replace(number + #"\s*x\s*"# + number, "$1*$2")
        replace("(?:the )?square root of " + number, "sqrt($1)")
        replace("(?:the )?cube root of " + number, "cbrt($1)")
        for (name, command) in [("sin(?:e)?", "sin"), ("cos(?:ine)?", "cos"), ("tan(?:gent)?", "tan")] {
            let phrase = "(?:the )?" + name + "(?: of)? " + number
            replace(phrase + #"\s*(?:degrees?|°)"#, command + "(to_radians($1))")
            replace(phrase + "(?: radians?)?", command + "($1)")
        }
        for name in ["average", "mean", "sum", "median"] where text.hasPrefix(name + " of ") {
            let list = String(text.dropFirst(name.count + 4))
                .replacingOccurrences(of: ", and ", with: " ")
                .replacingOccurrences(of: ", ", with: " ")
                .replacingOccurrences(of: " and ", with: " ")
                .split(separator: " ")
            guard list.count > 1, list.allSatisfy({ Double($0)?.isFinite == true }) else { return "" }
            return (name == "average" ? "mean" : name) + " " + list.joined(separator: " ")
        }
        if text.contains(" to "), !text.contains(" to the power of ") {
            replace("(?:convert )?" + number + #"\s*(?:degrees?|°) to radians?"#, "to_radians($1)")
            replace("(?:convert )?" + number + #" radians? to (?:degrees?|°)"#, "to_degrees($1)")
            let units = ["°c": "celsius", "°f": "fahrenheit", "kg": "kilograms", "lb": "pounds",
                         "lbs": "pounds", "ft": "feet", "m": "meters", "mi": "miles", "km": "kilometers",
                         "in": "inches", "cm": "centimeters", "foot": "feet", "inch": "inches",
                         "kilogram": "kilograms", "pound": "pounds", "mile": "miles", "meter": "meters"]
            let parts = text.replacingOccurrences(of: " degrees ", with: " ")
                .replacingOccurrences(of: "°", with: " °").split(separator: " ").map(String.init)
            let conversion = parts.dropFirst(parts.first == "convert" ? 1 : 0)
            if conversion.count == 4, let n = conversion.first, Double(n)?.isFinite == true,
               conversion.dropFirst(2).first == "to", let from = conversion.dropFirst().first, let to = conversion.last {
                let key = (units[from] ?? from) + "_to_" + (units[to] ?? to)
                if key == "feet_to_inches" { return n + "*12" }
                if key == "inches_to_feet" { return n + "/12" }
                if OperationRegistry.shared.getOperation(name: key)?.category == .conversions { return key + " " + n }
            }
        }
        text = " " + text + " "
        for (phrase, symbol) in [("multiplied by", "*"), ("divided by", "/"), ("to the power of", "^"),
                                 ("times", "*"), ("x", "*"), ("plus", "+"), ("minus", "-"), ("squared", "^2"), ("cubed", "^3")] {
            text = text.replacingOccurrences(of: " \(phrase) ", with: " \(symbol) ")
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    static func reference(_ query: String) throws -> String {
        let catalog = OperationRegistry.shared
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 128,
              let item = catalog.libraryMatches(name).first else { throw Problem.missing }
        guard let reference = catalog.references[item.name] else { return "\(item.name) · \(item.help)" }
        return "\(reference.usage)\n\(reference.help)\nTry \(reference.example)"
    }
}

/// English dictation may send "twenty five", "twenty-five" or "25".
/// Consume a complete number, keeping list punctuation and unknown words
/// for the calculator to validate. Never pass through a partial conversion.
private enum SpokenNumbers {
    static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                        "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                        "seventeen", "eighteen", "nineteen"]
    static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
                       "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    static let scales = ["billion": 1_000_000_000, "million": 1_000_000, "thousand": 1_000]

    static func normalize(_ text: String) -> String {
        var tokens = [String]()
        for part in text.split(separator: " ") {
            let suffix = part.last == "," || part.last == "!"
            let raw = String(suffix ? part.dropLast() : part)
            if raw.contains(","), raw.range(of: #"^[+\-−]?\d{1,3}(,\d{3})+(\.\d+)?$"#,
                                           options: .regularExpression) != nil {
                tokens.append(raw.replacingOccurrences(of: ",", with: ""))
            } else if let first = raw.first, first.isLetter {
                let pair = raw.components(separatedBy: CharacterSet(charactersIn: "-‐‑"))
                if pair.count == 2, tens[pair[0]] != nil,
                   let unit = small.firstIndex(of: pair[1]), (1...9).contains(unit) {
                    tokens.append(contentsOf: pair)
                } else { tokens.append(raw) }
            } else if !raw.isEmpty { tokens.append(raw) }
            if suffix, let mark = part.last { tokens.append(String(mark)) }
        }
        var words = tokens[...], result = [String]()
        func belowHundred() -> Int? {
            guard let word = words.first else { return nil }
            if let n = small.firstIndex(of: word) { words.removeFirst(); return n }
            guard let n = tens[word] else { return nil }
            words.removeFirst()
            if let digit = words.first, let u = small.firstIndex(of: digit), (1...9).contains(u) {
                words.removeFirst()
                return n + u
            }
            return n
        }
        func group() -> Int? {
            guard let n = belowHundred() else { return nil }
            guard (1...9).contains(n), words.first == "hundred" else { return n }
            words.removeFirst()
            let tail = words
            if words.first == "and" { words.removeFirst() }
            if let units = belowHundred() { return n * 100 + units }
            words = tail
            return n * 100
        }
        while !words.isEmpty {
            guard var n = group() else { result.append(words.removeFirst()); continue }
            var total = 0, previous = Int.max
            while let word = words.first, let scale = scales[word] {
                guard n > 0, scale < previous else { return "" }
                words.removeFirst()
                total += n * scale
                previous = scale
                let tail = words
                if words.first == "and" { words.removeFirst() }
                guard let next = group() else { words = tail; n = 0; break }
                n = next
            }
            var value = String(total + n)
            if words.first == "point" {
                words.removeFirst()
                value += "."
                while let word = words.first, let digit = small.firstIndex(of: word), digit < 10 {
                    value += String(digit)
                    words.removeFirst()
                }
                if value.last == "." { return "" }
            }
            result.append(value)
        }
        return result.joined(separator: " ").replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " !", with: "!")
    }
}

enum MathDestination: Equatable {
    case graph, scientific, library(String)
}

@Observable
final class CalculationRouter {
    static let shared = CalculationRouter()

    struct Request: Identifiable, Equatable {
        let id = UUID()
        let destination: MathDestination
    }
    private(set) var pending: Request?
    func open(_ destination: MathDestination) { pending = Request(destination: destination) }

    /// The intent can complete before the scene exists. Claim each request
    /// once and ignore work that a newer activation has superseded.
    func take(_ request: Request?) -> MathDestination? {
        guard let request, request == pending else { return nil }
        pending = nil
        return request.destination
    }
}

/// Only immutable, bundled reference material ever reaches Spotlight.
enum MathDiscovery {
    static let prefix = "com.codingzen.MathCLI.catalog."
    struct Card: Identifiable {
        let id: String
        let title: String
        let summary: String
        let keywords: [String]
        let destination: MathDestination
    }

    static var cards: [Card] {
        let catalog = OperationRegistry.shared
        let instruments = [
            Card(id: prefix + "graph", title: "Graphing calculator", summary: "Plot and trace equations in Math Zen.",
                 keywords: ["plot", "graph", "curves", "equations", "Math Zen"], destination: .graph),
            Card(id: prefix + "scientific", title: "Scientific calculator", summary: "Open the scientific keypad in Math Zen.",
                 keywords: ["math", "calculator", "trigonometry", "Math Zen"], destination: .scientific)
        ]
        return instruments + catalog.sorted.map { operation in
            let reference = catalog.references[operation.name]
            return Card(id: prefix + "command." + operation.name,
                        title: operation.name.replacingOccurrences(of: "_", with: " ").capitalized,
                        summary: reference?.help ?? operation.help,
                        keywords: [operation.name, operation.category.rawValue, "Math Zen"],
                        destination: .library(operation.name))
        }
    }

    static func destination(for id: String) -> MathDestination? {
        guard id.hasPrefix(prefix), id.utf8.count <= 160 else { return nil }
        switch String(id.dropFirst(prefix.count)) {
        case "graph": return .graph
        case "scientific": return .scientific
        case let key where key.hasPrefix("command."):
            let name = String(key.dropFirst("command.".count))
            guard OperationRegistry.shared.getOperation(name: name) != nil else { return nil }
            return .library(name)
        default: return nil
        }
    }
}
