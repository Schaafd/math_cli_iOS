import AppIntents
import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

struct CalculateWithMath: AppIntent {
    static let title: LocalizedStringResource = "Calculate an Expression"
    static let description = IntentDescription("Evaluate arithmetic, scientific functions, conversions or a pipeline without changing a notebook.")
    @Parameter(title: "Expression", description: "Try sqrt(144) or mean 2 4 9.",
               requestValueDialog: "What would you like to calculate?")
    var expression: String
    static var parameterSummary: some ParameterSummary { Summary("Calculate \(\.$expression)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let result = try QuickMath.answer(expression)
        return .result(value: result, dialog: "\(result)")
    }
}

struct LookUpMathCommand: AppIntent {
    static let title: LocalizedStringResource = "Look Up a Math Command"
    static let description = IntentDescription("Find a command, its arguments and a working example.")
    @Parameter(title: "Name or topic", requestValueDialog: "Which math command or topic?")
    var query: String
    static var parameterSummary: some ParameterSummary { Summary("Find help for \(\.$query)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let result = try QuickMath.reference(query)
        return .result(value: result, dialog: "\(result)")
    }
}

struct TypesetEquation: AppIntent {
    static let title: LocalizedStringResource = "Format an Equation"
    static let description = IntentDescription("Turn plain math into typeset text to use in other apps. This never runs the equation.")
    @Parameter(title: "Equation", requestValueDialog: "Which equation should I format?")
    var equation: String
    static var parameterSummary: some ParameterSummary { Summary("Format \(\.$equation)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard !equation.isEmpty, equation.utf8.count <= 4096 else { throw FormattingProblem() }
        let text = EquationFormat.pretty.equation(equation)
        return .result(value: text, dialog: "\(text)")
    }

    private struct FormattingProblem: LocalizedError {
        var errorDescription: String? { "Enter a short equation, like x^2 + pi." }
    }
}

struct OpenGraphingCalculator: AppIntent {
    static let title: LocalizedStringResource = "Open Graphing Calculator"
    static let description = IntentDescription("Continue plotting and tracing curves in Math Zen.")
    static let openAppWhenRun = true
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        CalculationRouter.shared.open(.graph)
        return .result()
    }
}

struct OpenScientificCalculator: AppIntent {
    static let title: LocalizedStringResource = "Open Scientific Calculator"
    static let description = IntentDescription("Show the scientific calculator without replacing a calculation.")
    static let openAppWhenRun = true
    @available(iOS 26, macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        CalculationRouter.shared.open(.scientific)
        return .result()
    }
}

struct MathAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CalculateWithMath(),
                    phrases: ["Calculate with \(.applicationName)", "Do math with \(.applicationName)"],
                    shortTitle: "Calculate", systemImageName: "plus.forwardslash.minus")
        AppShortcut(intent: OpenGraphingCalculator(),
                    phrases: ["Open graphs in \(.applicationName)", "Graph with \(.applicationName)"],
                    shortTitle: "Graph", systemImageName: "chart.xyaxis.line")
        AppShortcut(intent: OpenScientificCalculator(),
                    phrases: ["Open scientific calculator in \(.applicationName)"],
                    shortTitle: "Scientific", systemImageName: "function")
        AppShortcut(intent: LookUpMathCommand(),
                    phrases: ["Find a command in \(.applicationName)"],
                    shortTitle: "Find Command", systemImageName: "book")
        AppShortcut(intent: TypesetEquation(),
                    phrases: ["Format an equation with \(.applicationName)"],
                    shortTitle: "Format Equation", systemImageName: "textformat.superscript")
    }
}

/// Match the user's system Spotlight settings. Nothing from app storage,
/// including the answer to an intent, is used to build this index.
@MainActor
enum CatalogSpotlight {
    static func update(force: Bool = false) async throws {
        let defaults = WorkspaceDefaults.current
        let stamp = "\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")-\(OperationRegistry.shared.count)-3"
        guard !WorkspaceDefaults.testingUI, !WorkspaceDefaults.hostingTests,
              CSSearchableIndex.isIndexingAvailable(),
              force || defaults.string(forKey: "catalogIndexVersion") != stamp else { return }
        let domain = MathDiscovery.prefix + "public"
        let items = MathDiscovery.cards.map { card in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = card.title
            attributes.displayName = card.title
            attributes.contentDescription = card.summary
            attributes.keywords = card.keywords
            let item = CSSearchableItem(uniqueIdentifier: card.id, domainIdentifier: domain, attributeSet: attributes)
            item.expirationDate = .distantFuture
            return item
        }
        let index = CSSearchableIndex.default()
        try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        try await index.indexSearchableItems(items)
        defaults.set(stamp, forKey: "catalogIndexVersion")
    }

    /// Query the app's Core Spotlight index, not the submitted array. A
    /// successful write can still be waiting for the system to index it.
    static func indexedCount() async throws -> Int? {
        guard CSSearchableIndex.isIndexingAvailable() else { return nil }
        let expected = Dictionary(uniqueKeysWithValues: MathDiscovery.cards.map { ($0.id, $0.title) })
        let context = CSSearchQueryContext()
        context.fetchAttributes = ["title"]
        let query = CSSearchQuery(queryString: #"keywords == "Math Zen"cd"#, queryContext: context)
        var found = Set<String>()
        for try await hit in query.results {
            try Task.checkCancellation()
            let item = hit.item
            if let title = expected[item.uniqueIdentifier], title == item.attributeSet.title {
                found.insert(item.uniqueIdentifier)
            }
        }
        return found.count
    }

    static func open(_ activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType,
              let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let destination = MathDiscovery.destination(for: id) else { return }
        CalculationRouter.shared.open(destination)
    }
}
