import AppIntents
import AppKit
import CoreSpotlight
import SwiftUI

@main
struct MathCLIQuick: App {
    @NSApplicationDelegateAdaptor(QuickServices.self) private var services

    init() {
        // The packaged smoke check also catches a missing Commands.json.
        if CommandLine.arguments.contains("--check-integration") {
            let cards = MathDiscovery.cards
            guard OperationRegistry.shared.references.count == 307, cards.count == 309,
                  MathAppShortcuts.appShortcuts.count == 5,
                  (try? QuickMath.answer("15 times 8")) == "120",
                  (try? GraphCurve(CurveSpec(expression: "x^2")).point(3)?.y) == 9,
                  QuickServices.transform("sqrt(81)", format: false) == "9",
                  QuickServices.transform("pi*x^2", format: true)?.contains("π") == true,
                  QuickServices.transform("run demo", format: false) == nil
            else { exit(1) }
            print("Math CLI · 307 operations, 309 Spotlight entries, 5 App Shortcuts, 2 Services")
            exit(0)
        }
    }

    var body: some Scene {
        Window("Math CLI", id: "math") {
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
    var previous = ""
    var problem: String?
    var memory: Double?
    var degrees = false
    var layer = ScientificLayer.primary
    var equations = ["sin(x)", "cos(x)"]
    var window = GraphWindow.initial
    let engine = OperationExecutor()

    func press(_ key: String) {
        problem = nil
        do {
            if key == "MR" {
                input = try KeypadEdit.recall(memory, into: input)
            } else if ["MS", "MC", "M+", "M−"].contains(key) {
                memory = try KeypadEdit.memory(key, current: memory, input: input, engine: engine)
            } else if key == "AC" && input.isEmpty {
                previous = ""
                answer = nil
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
            previous = text
            input = ""
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

private struct QuickDesk: View {
    @State private var desk = DeskState()
    @FocusState private var focused: DeskPage?
    private let router = CalculationRouter.shared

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
        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    MathMark().frame(width: 30, height: 25)
                    Text(desk.previous.isEmpty ? "Quick calculation" : KeypadEdit.readout(desk.previous))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let memory = desk.memory {
                        Text("M  " + GraphInk.number(memory)).font(.caption.monospacedDigit())
                    }
                    if let answer = desk.answer {
                        ShareLink(item: EquationFormat.pretty.equation(desk.previous, answer: answer))
                            .labelStyle(.iconOnly)
                    }
                }.foregroundStyle(Color(rgb: 0x86ECD5))
                TextField("Type an expression or command", text: $desk.input)
                    .focused($focused, equals: .scientific)
                    .textFieldStyle(.plain)
                    .font(.system(.title, design: .rounded, weight: .medium))
                    .onSubmit { desk.calculate() }
                    .onChange(of: desk.input) { _, _ in desk.problem = nil }
                HStack {
                    if let problem = desk.problem {
                        Text(problem).font(.callout).foregroundStyle(.orange).lineLimit(2)
                    } else if !desk.input.isEmpty {
                        Text(desk.engine.preview(desk.input).map { "≈ " + $0.displayed(places: 10) } ?? " ")
                            .lineLimit(1).foregroundStyle(.secondary)
                    } else {
                        Text(desk.answer ?? "0").textSelection(.enabled).lineLimit(1)
                            .font(.system(.title2, design: .monospaced, weight: .semibold))
                    }
                    Spacer()
                    Button { desk.press("delete") } label: { Image(systemName: "delete.left") }.help("Delete")
                    Button("AC") { desk.press("AC") }.help("Clear")
                    Button("Calculate") { desk.calculate() }.buttonStyle(.borderedProminent)
                        .tint(Color(rgb: 0x046B62)).disabled(desk.input.isEmpty)
                }.frame(minHeight: 32)
            }
            .padding(20)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .background(InstrumentPalette(night: true).screen, in: RoundedRectangle(cornerRadius: 22))
            HStack {
                Picker("Keys", selection: $desk.layer) {
                    ForEach(ScientificLayer.allCases) { Text($0.name).tag($0) }
                }.labelsHidden().frame(maxWidth: 246)
                Spacer()
                Picker("Angles", selection: $desk.degrees) {
                    Text("RAD").tag(false)
                    Text("DEG").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 122)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<3) { row in
                    GridRow {
                        ForEach(0..<5) { col in
                            let key = row < 2 ? desk.layer.keys[row * 5 + col] : ["()", "÷", "×", "−", "+"][col]
                            Button {
                                desk.press(key)
                                focused = .scientific
                            } label: {
                                Text(key).font(.system(.title3, design: .rounded, weight: .medium))
                                    .frame(maxWidth: .infinity, minHeight: 29, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .help(ScientificLayer.label(key))
                            .accessibilityLabel(ScientificLayer.label(key))
                        }
                    }
                }
            }
        }
    }

    private var library: some View {
        @Bindable var desk = desk
        let catalog = OperationRegistry.shared
        let results = catalog.searchOperations(query: desk.query).map(\.1)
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
