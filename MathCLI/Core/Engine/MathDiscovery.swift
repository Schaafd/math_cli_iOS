import Foundation
import Observation

/// A shortcut gets the same bounded, side-effect-free pass as a live preview,
/// with neither the current answer nor any notebook attached.
enum QuickMath {
    enum Problem: LocalizedError {
        case invalid, missing
        var errorDescription: String? {
            switch self {
            case .invalid: "Try 15 times 8, sqrt(144) or mean 2 4 9. Open Math CLI for notebook variables and scripts."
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
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                     "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                     "eighteen", "nineteen", "twenty"]
        var text = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "?!"))
        for prefix in ["what is ", "what’s ", "what's ", "calculate "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        if text.last == "." { text.removeLast() }
        text = text.split(separator: " ").map { token -> String in
            let suffix = token.hasSuffix(",") ? "," : ""
            if let number = words.firstIndex(of: String(token.dropLast(suffix.count))) {
                return String(number) + suffix
            }
            return String(token)
        }.joined(separator: " ").replacingOccurrences(of: "negative ", with: "-")
        let number = #"([−+-]?(?:\d+(?:\.\d*)?|\.\d+))"#
        func replace(_ pattern: String, _ output: String) {
            text = text.replacingOccurrences(of: "^" + pattern + "$", with: output, options: .regularExpression)
        }
        replace(number + #"\s*(?:percent|%) of "# + number, "($1/100)*$2")
        replace(number + #"\s*x\s*"# + number, "$1*$2")
        replace("(?:the )?square root of " + number, "sqrt($1)")
        replace("(?:the )?cube root of " + number, "cbrt($1)")
        for (name, command) in [("sin(?:e)?", "sin"), ("cos(?:ine)?", "cos"), ("tan(?:gent)?", "tan")] {
            let phrase = name + "(?: of)? " + number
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
            let units = ["°c": "celsius", "°f": "fahrenheit", "kg": "kilograms", "lb": "pounds",
                         "lbs": "pounds", "ft": "feet", "m": "meters", "mi": "miles", "km": "kilometers"]
            let parts = text.replacingOccurrences(of: " degrees ", with: " ")
                .replacingOccurrences(of: "°", with: " °").split(separator: " ").map(String.init)
            let conversion = parts.dropFirst(parts.first == "convert" ? 1 : 0)
            if conversion.count == 4, let n = conversion.first, Double(n)?.isFinite == true,
               conversion.dropFirst(2).first == "to", let from = conversion.dropFirst().first, let to = conversion.last {
                let key = (units[from] ?? from) + "_to_" + (units[to] ?? to)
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
            Card(id: prefix + "graph", title: "Graphing calculator", summary: "Plot and trace equations in Math CLI.",
                 keywords: ["plot", "graph", "curves", "equations", "Math CLI"], destination: .graph),
            Card(id: prefix + "scientific", title: "Scientific calculator", summary: "Open the scientific keypad in Math CLI.",
                 keywords: ["math", "calculator", "trigonometry", "Math CLI"], destination: .scientific)
        ]
        return instruments + catalog.sorted.map { operation in
            let reference = catalog.references[operation.name]
            return Card(id: prefix + "command." + operation.name,
                        title: operation.name.replacingOccurrences(of: "_", with: " ").capitalized,
                        summary: reference?.help ?? operation.help,
                        keywords: [operation.name, operation.category.rawValue, "Math CLI"],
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
