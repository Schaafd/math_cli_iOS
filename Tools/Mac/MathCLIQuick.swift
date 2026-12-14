import AppIntents
import AppKit
import CoreSpotlight
import SwiftUI

@main
struct MathCLIQuick: App {
    @NSApplicationDelegateAdaptor(QuickServices.self) private var services

    init() {
        if CommandLine.arguments.dropFirst().first == "--render-equations" { DeskEquations.renderInput() }
        // Only the installed app can query its private Core Spotlight index.
        if CommandLine.arguments.contains("--check-spotlight") {
            Task { @MainActor in
                do {
                    try await CatalogSpotlight.update()
                    let expected = MathDiscovery.cards.count
                    for attempt in 1...12 {
                        guard let count = try await CatalogSpotlight.indexedCount() else {
                            print("Indexing is unavailable on this Mac.")
                            exit(2)
                        }
                        if count == expected || attempt == 12 {
                            print("Core Spotlight returned \(count) of \(expected) matching commands and tools.")
                            exit(count == expected ? 0 : 1)
                        }
                        try await Task.sleep(for: .seconds(1))
                    }
                } catch { print("Core Spotlight query failed: \(error.localizedDescription)") }
                exit(1)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(30))
            exit(1)
        }
        // The packaged smoke check also catches a missing Commands.json.
        if CommandLine.arguments.contains("--check-integration") {
            let cards = MathDiscovery.cards
            let domain = "MathCLI.Check." + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: domain) else { exit(1) }
            let desk = DeskState(engine: OperationExecutor(variableStore: VariableStore(defaults: defaults),
                                                           functionRegistry: FunctionRegistry(defaults: defaults)))
            desk.degrees = true
            for key in ["sin", "3", "0", "=", "MS", "×", "8", "="] { desk.press(key) }
            defaults.removePersistentDomain(forName: domain)
            guard Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Math Zen",
                  Bundle.main.bundleIdentifier == "com.codingzen.MathCLI.Quick",
                  cards.allSatisfy({ $0.keywords.contains("Math Zen") }),
                  desk.answer == "4", abs((desk.memory ?? 0) - 0.5) < 1e-12 else {
                print("Scientific keypad failed the degree, memory or equals check.")
                exit(1)
            }
            guard OperationRegistry.shared.references.count == 307, cards.count == 309,
                  MathAppShortcuts.appShortcuts.count == 5,
                  (try? QuickMath.spokenExamples.map { try QuickMath.answer($0) }) == ["120", "0.5", "60", "5"],
                  (try? GraphCurve(CurveSpec(expression: "x^2")).point(3)?.y) == 9,
                  QuickServices.transform("sqrt(81)", format: false) == "9",
                  QuickServices.transform("pi*x^2", format: true)?.contains("π") == true,
                  QuickServices.transform("run demo", format: false) == nil
            else { exit(1) }
            print("Math Zen · 307 operations, 309 Spotlight entries, 5 App Shortcuts, 2 Services")
            exit(0)
        }
    }

    var body: some Scene {
        Window("Math Zen", id: "math") {
            QuickDesk()
                .onContinueUserActivity(CSSearchableItemActionType, perform: CatalogSpotlight.open)
        }
        .defaultSize(width: 710, height: 540)
        .commands {
            CommandMenu("Calculator") {
                Button("Scientific Calculator") { CalculationRouter.shared.open(.scientific) }
                    .keyboardShortcut("1")
                Button("Graph") { CalculationRouter.shared.open(.graph) }
                    .keyboardShortcut("2")
                Button("Command Library") { CalculationRouter.shared.open(.library("")) }
                    .keyboardShortcut("3")
            }
        }
    }
}

/// Services act only on the user-selected text handed to us by the system.
/// Never read or replace the general pasteboard while handling a service.
final class QuickServices: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        MathAppShortcuts.updateAppShortcutParameters()
        Task {
            do { try await CatalogSpotlight.update() }
            catch { NSLog("The command catalog could not be indexed.") }
        }
    }

    static func transform(_ text: String, format: Bool) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf8.count <= 4096 else { return nil }
        return format ? EquationFormat.pretty.equation(text) : try? QuickMath.answer(text)
    }

    @objc func calculateSelection(_ board: NSPasteboard, userData: String?,
                                  error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        transformSelection(board, format: false, error: error)
    }

    @objc func formatSelection(_ board: NSPasteboard, userData: String?,
                               error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        transformSelection(board, format: true, error: error)
    }

    private func transformSelection(_ board: NSPasteboard, format: Bool,
                                    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = board.string(forType: .string), let result = Self.transform(text, format: format)
        else { error.pointee = "Select a short expression, such as sqrt(144) + 9."; return }
        board.clearContents()
        board.setString(result, forType: .string)
    }
}

private enum DeskPage: String, CaseIterable, Identifiable {
    case scientific = "Scientific", graph = "Graph", library = "Commands"
    var id: Self { self }
}

@Observable
private final class DeskState {
    var page = DeskPage.scientific
    var input = ""
    var query = ""
    var answer: String?
    var exactAnswer: String?
    var previous = ""
    var problem: String?
    var memory: Double?
    var degrees = false
    var layer = ScientificLayer.primary
    var equations = ["sin(x)", "cos(x)"]
    var window = GraphWindow.initial
    let engine: OperationExecutor
    init(engine: OperationExecutor? = nil) { self.engine = engine ?? OperationExecutor() }

    func press(_ key: String) {
        if key == "=" { calculate(); return }
        problem = nil
        do {
            if key == "MR" {
                input = try KeypadEdit.recall(memory, into: input)
            } else if ["MS", "MC", "M+", "M−"].contains(key) {
                memory = try KeypadEdit.memory(key, current: memory, input: input, engine: engine)
            } else if key == "AC" && input.isEmpty {
                previous = ""
                answer = nil
                exactAnswer = nil
            } else if key == "delete" && input.isEmpty {
                input = previous
            } else {
                let token = ScientificLayer.token(key, degrees: degrees)
                input = KeypadEdit.insert(token, into: input, continueAnswer: input.isEmpty && answer != nil)
            }
        } catch { problem = error.localizedDescription }
    }

    func calculate() {
        let text = KeypadEdit.completed(input.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return }
        do {
            let result = try engine.execute(command: text)
            answer = result.displayed(places: 12)
            exactAnswer = result.argument
            previous = text
            input = ""
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

private struct DeskKeyStyle: ButtonStyle {
    let key: String
    let function: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let strong = contrast == .increased
        let palette = InstrumentPalette(night: scheme == .dark || strong, contrast: strong)
        let action = ["÷", "×", "−", "+"].contains(key)
        let utility = ["AC", "()", "delete"].contains(key)
        let ink = key == "=" ? Color(rgb: 0x332013) : (function || action ? palette.tint : palette.digit)
        let fill = key == "=" ? palette.highlight : (action ? palette.symbolKey :
            (function || utility ? palette.utilityKey : palette.key))
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        configuration.label
            .font(.system(size: function ? 16 : (action || key == "=" ? 22 : 18),
                          weight: key == "=" ? .bold : .medium, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 32, maxHeight: .infinity)
            .foregroundStyle(ink)
            .background {
                shape.fill(fill)
                    .overlay(shape.fill(ink.opacity(configuration.isPressed ? 0.22 : (hovered ? 0.09 : 0))))
                    .overlay(shape.strokeBorder(ink.opacity(strong ? 1 : (hovered ? 0.46 : 0.12)), lineWidth: strong ? 2 : 1))
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .scaleEffect(configuration.isPressed && !still ? 0.97 : 1)
            .animation(still ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

private struct DeskAction: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !solid, contrast == .standard {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct QuickDesk: View {
    @State private var desk = DeskState()
    @State private var sharing: SharedCalculation?
    @FocusState private var focused: DeskPage?
    private let router = CalculationRouter.shared
    private let arithmetic = [
        ["AC", "()", "delete", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"],
        ["1", "2", "3", "+"], ["±", "0", ".", "="]
    ]

    var body: some View {
        @Bindable var desk = desk
        VStack(spacing: 14) {
            Picker("Calculator", selection: $desk.page) {
                ForEach(DeskPage.allCases) { item in Text(item.rawValue).tag(item) }
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 378)
            switch desk.page {
            case .scientific: calculator
            case .graph: DeskGraph(desk: desk)
            case .library: library
            }
        }
        .padding(18)
        .frame(minWidth: 545, minHeight: 472)
        .sheet(item: $sharing) { DeskEquationPanel(row: $0) }
        .onChange(of: router.pending, initial: true) { _, request in
            if let destination = router.take(request) {
                switch destination {
                case .graph: desk.page = .graph
                case .scientific: desk.page = .scientific
                case .library(let search): desk.query = search; desk.page = .library
                }
                NSApp.activate()
            }
            focused = desk.page
        }
        .onChange(of: desk.page) { _, page in focused = page }
    }

    private var calculator: some View {
        @Bindable var desk = desk
        return VStack(spacing: 12) {
            readout
            HStack(spacing: 12) {
                HStack(spacing: 1) {
                    Button(desk.layer.name) {
                        desk.layer = desk.layer.advanced(by: 1)
                        focused = .scientific
                    }
                    .help("Next function layer")
                    .lineLimit(1)
                    Menu {
                        Picker("Keys", selection: $desk.layer) {
                            ForEach(ScientificLayer.allCases) { Text($0.name).tag($0) }
                        }.pickerStyle(.inline)
                    } label: { Image(systemName: "chevron.down").frame(width: 18) }
                    .menuIndicator(.hidden)
                    .menuOrder(.fixed)
                    .accessibilityLabel("Choose function layer")
                    .help("Choose function layer")
                }
                .frame(maxWidth: 224, alignment: .leading)
                Spacer(minLength: 8)
                Button("Ans") { desk.press("ans"); focused = .scientific }
                    .modifier(DeskAction()).help("Insert previous answer")
                Picker("Angles", selection: $desk.degrees) {
                    Text("RAD").tag(false)
                    Text("DEG").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 122)
            }
            let functions = desk.layer.keys
            VStack(spacing: 7) {
                ForEach(arithmetic.indices, id: \.self) { row in
                    HStack(spacing: 8) {
                        key(functions[2 * row], function: true)
                        key(functions[2 * row + 1], function: true)
                        Divider().padding(.horizontal, 1).accessibilityHidden(true)
                        ForEach(arithmetic[row], id: \.self) { item in key(item) }
                    }
                }
            }
        }
    }

    private func key(_ title: String, function: Bool = false) -> some View {
        let hint = ["=": "Calculate", "AC": "Clear", "delete": "Delete", "()": "Parentheses",
                    "÷": "Divide", "×": "Multiply", "−": "Subtract", "+": "Add",
                    "±": "Change sign", ".": "Decimal point"][title] ?? ScientificLayer.label(title)
        return Button { desk.press(title); focused = .scientific } label: {
            if title == "delete" { Image(systemName: "delete.left") }
            else { Text(title) }
        }
        .buttonStyle(DeskKeyStyle(key: title, function: function))
        .help(hint).accessibilityLabel(hint)
    }

    private var readout: some View {
        @Bindable var desk = desk
        let preview = desk.input.isEmpty ? nil : desk.engine.preview(KeypadEdit.completed(desk.input))
        let answered = desk.input.isEmpty && desk.answer != nil
        return VStack(spacing: 7) {
            HStack(spacing: 10) {
                MathMark().frame(width: 28, height: 24)
                Text(desk.previous.isEmpty ? "Quick calculation" :
                     EquationFormat.pretty.equation(KeypadEdit.readout(desk.previous)))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                if let memory = desk.memory {
                    Text("M  " + GraphInk.number(memory)).font(.caption.monospacedDigit())
                }
                if !desk.input.isEmpty || desk.answer != nil {
                    Button {
                        sharing = desk.input.isEmpty
                            ? SharedCalculation(expression: desk.previous, answer: desk.exactAnswer)
                            : SharedCalculation(expression: desk.input)
                    } label: { Text("LaTeX") }
                    .help("Format this calculation")
                    .modifier(DeskAction())
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                }
                if let answer = desk.answer {
                    ShareLink(item: EquationFormat.pretty.equation(desk.previous, answer: answer))
                        .labelStyle(.iconOnly).modifier(DeskAction())
                }
            }
            .frame(height: 28)
            .foregroundStyle(Color(rgb: 0x86ECD5))
            TextField(answered ? "Next calculation" : "Type an expression or command", text: $desk.input)
                .focused($focused, equals: .scientific)
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .medium, design: .rounded))
                .onSubmit { desk.calculate() }
                .onChange(of: desk.input) { _, _ in desk.problem = nil }
            HStack {
                Spacer(minLength: 0)
                if let problem = desk.problem {
                    Text(problem).font(.callout).foregroundStyle(Color(rgb: 0xFFD4B9)).lineLimit(2)
                } else {
                    Text(answered ? desk.answer ?? "0" :
                        (preview.map { "≈ " + $0.displayed(places: 10) } ?? (desk.input.isEmpty ? "0" : "")))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).truncationMode(.middle)
                        .textSelection(.enabled).accessibilityLabel(answered ? "Result" : "Preview")
                        .accessibilityValue(answered ? desk.answer ?? "0" : preview?.description ?? "")
                }
            }
            .frame(height: 44)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .foregroundStyle(.white)
        .tint(Color(rgb: 0x86ECD5))
        .environment(\.colorScheme, .dark)
        .background(InstrumentPalette(night: true).screen, in: RoundedRectangle(cornerRadius: 22))
    }

    private var library: some View {
        @Bindable var desk = desk
        let catalog = OperationRegistry.shared
        let results = catalog.libraryMatches(desk.query)
        return VStack {
            TextField("Search \(catalog.count) commands", text: $desk.query)
                .textFieldStyle(.roundedBorder).focused($focused, equals: .library)
            List(results) { operation in
                let ref = catalog.references[operation.name]
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ref?.usage ?? operation.name).font(.body.monospaced().bold())
                        Text(ref?.help ?? operation.help).foregroundStyle(.secondary)
                        if let example = ref?.example {
                            Text(example).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    if let example = ref?.example {
                        Button("Use example") {
                            desk.input = example
                            desk.page = .scientific
                        }
                    }
                }.padding(.vertical, 8)
            }
            .overlay {
                if results.isEmpty { ContentUnavailableView.search(text: desk.query) }
            }
        }
    }
}

private struct DeskGraph: View {
    @Bindable var desk: DeskState
    @State private var lines = [GraphLine]()
    @State private var trace: GraphPoint?
    @State private var message: String?
    @State private var start: GraphWindow?
    @State private var sampler = GraphSampler()
    @FocusState private var editing: Int?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var patterns
    @Environment(\.colorScheme) private var scheme

    private struct Draw: Equatable {
        let equations: [String]
        let window: GraphWindow
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 18) {
                ForEach(0..<2) { index in
                    HStack {
                        Text(index == 0 ? "f(x)" : "g(x)").bold()
                            .foregroundStyle(GraphInk.color(index, night: scheme == .dark))
                        TextField(index == 0 ? "sin(x)" : "Add a curve", text: $desk.equations[index])
                            .textFieldStyle(.roundedBorder).focused($editing, equals: index)
                            .accessibilityLabel(index == 0 ? "First curve" : "Second curve")
                    }
                }
            }
            GeometryReader { proxy in
                let size = proxy.size
                GraphPaper(window: desk.window, lines: lines, selected: lines.first?.id, trace: trace,
                           contrast: contrast == .increased, patterned: patterns)
                    .clipShape(RoundedRectangle(cornerRadius: 19))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                        if start == nil { start = desk.window }
                        guard let window = start, size.width > 0, size.height > 0 else { return }
                        desk.window = window.shifted(x: -value.translation.width * window.width / size.width,
                                                    y: value.translation.height * window.height / size.height)
                    }.onEnded { _ in start = nil })
                    .onContinuousHover { phase in
                        if case .active(let point) = phase, size.width > 0 {
                            trace = lines.first?.curve.point(desk.window.xMin + point.x * desk.window.width / size.width)
                        } else { trace = nil }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Graph of " + desk.equations.filter { !$0.isEmpty }.joined(separator: " and "))
            }
            HStack {
                if let message {
                    Text(message).lineLimit(2).foregroundStyle(.secondary)
                } else if let trace {
                    Text("x  \(GraphInk.number(trace.x))     y  \(GraphInk.number(trace.y))").monospacedDigit()
                } else {
                    Text("Drag to pan. Hover to trace.").foregroundStyle(.secondary)
                }
                Spacer()
                Button { desk.window = desk.window.zoom(by: 0.65) } label: { Image(systemName: "minus") }
                    .help("Zoom out").accessibilityLabel("Zoom out")
                Button { desk.window = desk.window.zoom(by: 1.55) } label: { Image(systemName: "plus") }
                    .help("Zoom in").accessibilityLabel("Zoom in")
                Button("Fit") {
                    if let fitted = desk.window.fit(lines.flatMap(\.points), bothAxes: false, aspect: 1) { desk.window = fitted }
                }.disabled(lines.isEmpty)
                Button("Reset") { desk.window = .initial }
            }
        }
        .onAppear { editing = 0 }
        .task(id: Draw(equations: desk.equations, window: desk.window)) {
            let window = desk.window
            var curves = [GraphCurve]()
            var issue: String?
            for (index, expression) in desk.equations.enumerated() where !expression.isEmpty {
                do { curves.append(try GraphCurve(CurveSpec(expression: expression, color: index), engine: desk.engine)) }
                catch { issue = error.localizedDescription }
            }
            let sample = await sampler.draw(curves, window: window, count: 1220)
            if !Task.isCancelled {
                lines = sample
                trace = nil
                message = issue
            }
        }
    }
}
