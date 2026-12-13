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
        var text = " " + source.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
        for (phrase, symbol) in [("multiplied by", "*"), ("divided by", "/"), ("to the power of", "^"),
                                 ("times", "*"), ("plus", "+"), ("minus", "-"), ("squared", "^2"), ("cubed", "^3")] {
            text = text.replacingOccurrences(of: " \(phrase) ", with: " \(symbol) ")
        }
        guard let value = engine.preview(text.trimmingCharacters(in: .whitespaces)), value.description.utf8.count <= 1024
        else { throw Problem.invalid }
        return value.description
    }

    static func reference(_ query: String) throws -> String {
        let catalog = OperationRegistry.shared
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 128,
              let item = catalog.searchOperations(query: name).first?.1 else { throw Problem.missing }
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
                 keywords: ["plot", "graph", "curves", "equations"], destination: .graph),
            Card(id: prefix + "scientific", title: "Scientific calculator", summary: "Open the scientific keypad in Math CLI.",
                 keywords: ["math", "calculator", "trigonometry"], destination: .scientific)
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
