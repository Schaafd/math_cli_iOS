import SwiftUI
import UIKit
import AudioToolbox

/// A single short, bundled system sound. Playback does not change the
/// audio session, the device volume or the user's silent-mode setting.
private enum GraphSnap {
    static let sound: SystemSoundID? = {
        guard let url = Bundle.main.url(forResource: "GraphSnap", withExtension: "wav") else { return nil }
        var id: SystemSoundID = 0
        return AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr ? id : nil
    }()
}

/// A hinge change may briefly deactivate the window. Wait for the new panel
/// to become active, but never replay an old click after leaving the app.
struct DockFeedback {
    private var generation = 0
    private var phase: ScenePhase = .inactive
    private var pending: ContinuousClock.Instant?

    @discardableResult
    mutating func begin() -> Int {
        generation &+= 1
        pending = nil
        return generation
    }

    mutating func landed(_ ticket: Int, at now: ContinuousClock.Instant = .now) -> Bool {
        guard generation == ticket else { return false }
        begin()
        if phase == .inactive { pending = now }
        return phase == .active
    }

    mutating func scene(_ next: ScenePhase, at now: ContinuousClock.Instant = .now) -> Bool {
        phase = next
        if next == .background { begin() }
        guard next == .active, let pending else { return false }
        self.pending = nil
        return now - pending < .seconds(1)
    }
}

struct CalculatorView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(SessionManager.self) private var sessions
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("workspaceMode") private var mode = WorkspaceMode.automatic.rawValue
    @AppStorage("calculatorPanelHeight") private var padHeight = 0.0
    @AppStorage("calculatorInputPanel") private var selectedPanel = CalculatorInputPanel.calculator.rawValue
    @AppStorage("enableSuggestions") private var suggestions = true
    @AppStorage("decimalPlaces") private var places = 10
    @AppStorage("calculatorTextFont") private var font = MathCLITextFont.rounded.rawValue
    @AppStorage("calculatorTextColor") private var color = MathCLITextColor.theme.rawValue
    @FocusState private var typing: Bool
    @State private var keyboardRequest: Task<Void, Never>?
    @State private var showingIssue = false
    #if DEBUG
    var testDivisions: [CGRect]?
    #endif

    private enum Presentation { case calculator, graph, pair }

    @Environment(\.scenePhase) private var phase
    @AppStorage("enableHaptics") private var haptics = true
    @AppStorage("graphSnapSound") private var graphSnapSound = true
    @State private var presentation = Presentation.calculator
    @State private var pairOverride: Bool?
    @State private var feedback = DockFeedback()
    @State private var snaps = 0

    var body: some View {
        GeometryReader { proxy in
            let divisions = folds(in: proxy)
            let regular = sizeClass == .regular
            let dock = WorkspaceGeometry.dock(size: proxy.size, regular: regular, divisions: divisions, typing: typing)
            let wantsPair = pairOverride ?? WorkspaceGeometry.prefersDock(size: proxy.size, regular: regular,
                                                                          mode: workspace)
            let target: Presentation = !model.graphing ? .calculator : (dock != nil && wantsPair ? .pair : .graph)
            let pair = presentation == .pair ? dock : nil
            let hidden = presentation == .graph || (presentation == .pair && pair == nil)
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let graph = pair?.display ?? bounds
            let panel = pair?.controls ?? bounds
            let layout = pair == nil ? layout(for: proxy, divisions: divisions)
                                     : WorkspaceGeometry.dockedCalculator(size: panel.size, typing: typing)
            ZStack(alignment: .topLeading) {
                // Keep one graph hierarchy across display changes. Its editor,
                // inspection point, bounds and in-flight samples stay alive.
                if presentation != .calculator, let session = sessions.currentSession {
                    GraphWorkspace(session: session, docked: pair != nil,
                                   toggleWidth: dock == nil ? nil : {
                                       typing = false
                                       pairOverride = pair == nil
                                   })
                        .id(session.id)
                        .frame(width: graph.width, height: graph.height)
                        .position(x: graph.midX, y: graph.midY)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                calculator(layout: layout, size: panel.size, paired: pair != nil,
                           safeArea: insets(proxy.safeAreaInsets, pair: pair))
                    .background(palette.screen)
                    .position(x: panel.midX, y: panel.midY)
                    .offset(x: hidden && !reduceMotion ? bounds.width : 0)
                    .opacity(hidden ? 0 : 1)
                    .disabled(hidden)
                    .allowsHitTesting(!hidden)
                    .behindFullGraph(hidden)
            }
            .frame(width: bounds.width, height: bounds.height)
            .onChange(of: target, initial: true) { _, value in present(value) }
            .onChange(of: regular) { _, value in if !value { pairOverride = nil } }
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.72), trigger: snaps) { _, _ in haptics }
        .onChange(of: phase, initial: true) { _, phase in
            if feedback.scene(phase) { snapIntoPlace() }
        }
        .onChange(of: model.graphing) { _, showing in
            typing = false
            if !showing { pairOverride = nil }
        }
        .background(palette.screen.ignoresSafeArea())
        .tint(palette.glow)
        .onChange(of: sessions.currentSession?.id) { _, _ in
            model.graphing = false
            model.resetForSession()
        }
        .onChange(of: model.dismissKeyboard) { _, _ in
            keyboardRequest?.cancel()
            typing = false
        }
        .onChange(of: model.requestKeyboard) { _, _ in
            keyboardRequest?.cancel()
            keyboardRequest = Task {
                // Give the system sheet a chance to hand first responder back.
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled && model.sheet == nil { typing = true }
            }
        }
        .onChange(of: model.sheet?.id) { _, id in
            if id != nil { typing = false }
        }
        .task(id: model.input) {
            guard !model.input.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            model.refreshPreview()
        }
        .task(id: model.copied) {
            guard model.copied else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { model.copied = false }
        }
        .onDisappear { keyboardRequest?.cancel(); feedback.begin() }
        .alert("Check the calculation", isPresented: $showingIssue) {
            Button("Edit") { typing = true }
            Button("Open Library") { model.openCommands(CommandCompletion(model.input).command) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
        .onChange(of: model.error) { _, error in
            if let error { UIAccessibility.post(notification: .announcement, argument: error) }
        }
        .onChange(of: model.success) { _, _ in
            if let text = model.last?.result { UIAccessibility.post(notification: .announcement, argument: String(text.prefix(200))) }
        }
    }

    private var workspace: WorkspaceMode { WorkspaceMode(rawValue: mode) ?? .automatic }

    private func folds(in proxy: GeometryProxy) -> [CGRect] {
        #if DEBUG
        if let testDivisions { return testDivisions }
        #endif
        return WorkspaceGeometry.divisions(in: proxy)
    }

    private func insets(_ insets: EdgeInsets, pair: WorkspaceGeometry?) -> EdgeInsets {
        guard let pair else { return insets }
        var result = insets
        if pair.split { result.leading = 0 }
        else { result.top = 0 }
        return result
    }

    private var presentationAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let spring = Animation.spring(duration: 0.38, bounce: 0.08)
        #if DEBUG && targetEnvironment(simulator)
        if WorkspaceDefaults.testingUI, ProcessInfo.processInfo.arguments.contains("-UITestInspectDock") {
            return spring.speed(1.0 / 20)
        }
        #endif
        return spring
    }

    private func present(_ next: Presentation) {
        guard presentation != next else { return }
        let current = feedback.begin()
        withAnimation(presentationAnimation, completionCriteria: .logicallyComplete) {
            presentation = next
        } completion: {
            if next == .pair, feedback.landed(current) { snapIntoPlace() }
        }
    }

    private func snapIntoPlace() {
        guard presentation == .pair, model.graphing else { return }
        snaps &+= 1
        if graphSnapSound, let id = GraphSnap.sound { AudioServicesPlaySystemSound(id) }
    }

    private func calculator(layout: WorkspaceGeometry, size: CGSize, paired: Bool, safeArea: EdgeInsets) -> some View {
        ZStack(alignment: .topLeading) {
            screen(size: layout.display.size, separateControls: typing && layout.controls.height > 0)
                .frame(width: layout.display.width, height: layout.display.height)
                .position(x: layout.display.midX, y: layout.display.midY)
            if layout.controls.height > 0 {
                if typing {
                    VStack(spacing: 12) {
                        if layout.controls.height >= 200 { CommandCompanion() }
                        commandAccessories
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, layout.controls.height >= 200 ? 12 : 0)
                    .frame(width: layout.controls.width, height: layout.controls.height)
                    .position(x: layout.controls.midX, y: layout.controls.midY)
                } else {
                    CalculatorKeypad(size: layout.controls.size, split: layout.split, docked: paired,
                                     safeArea: safeArea, onSubmit: submit, onType: { typing = true })
                        .position(x: layout.controls.midX, y: layout.controls.midY)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func layout(for proxy: GeometryProxy, divisions: [CGRect]) -> WorkspaceGeometry {
        let autoScience = selectedPanel == CalculatorInputPanel.scientific.rawValue && padHeight == 0 &&
            proxy.size.width < 620 && proxy.size.height >= 620
        return WorkspaceGeometry.resolve(size: proxy.size, regular: sizeClass == .regular,
                                         mode: workspace,
                                         typing: typing, divisions: divisions,
                                         preferredHeight: autoScience ? min(522, max(428, proxy.size.height * 0.60)) : padHeight)
    }

    private func screen(size: CGSize, separateControls: Bool) -> some View {
        let compact = size.height < 275
        let tiny = size.height < 174
        let inset: CGFloat = size.width < 335 ? 12 : 20
        let hideHeader = tiny && typing
        let showAccessories = typing && !separateControls && size.height >= 210
        let showsPipeline = typing && suggestions && size.height >= 310 && model.previewSteps.count > 1
        let latest = model.last
        let readout = model.input.isEmpty && !typing ? latest : nil
        let numeric = readout.flatMap { entry -> String? in
            guard let value = entry.value, value.isNumericAnswer else { return nil }
            return value.displayed(places: places)
        }
        return VStack(spacing: 0) {
            if !hideHeader {
                InstrumentControls {
                    header(inset: inset, narrow: size.width < 267, wide: size.width >= 580).padding(.top, compact ? 0 : 4)
                }
            }
            if showsPipeline {
                PipelinePreview(steps: model.previewSteps, places: places)
                    .padding(.horizontal, inset)
                    .padding(.vertical, 10)
            } else if typing && !separateControls && suggestions && model.input.isEmpty &&
                model.visible.isEmpty && size.height > 333 && !typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Spacer(minLength: 0)
                    Text("Try a command").font(.subheadline.weight(.semibold))
                    CommandExamples()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, inset + 5)
                .frame(maxWidth: 470)
            } else if !tiny {
                TapeView(latestOnDisplay: numeric != nil, typing: typing, inset: inset, places: places)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Spacer(minLength: 0)
            }
            if model.error != nil || (!tiny && !showsPipeline && (numeric != nil || model.preview != nil || model.copied)) {
                contextLine(number: numeric, latest: readout, compact: compact)
                    .padding(.horizontal, inset)
            }
            entryRow(number: numeric, latest: readout, compact: compact || typing, width: size.width)
                .padding(.horizontal, inset)
                .padding(.top, compact ? 0 : 3)
                .padding(.bottom, compact || typing ? 4 : 15)
            if showAccessories {
                commandAccessories.padding(.horizontal, inset).padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
    }

    private var shareable: SharedCalculation? {
        if !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return SharedCalculation(expression: model.input)
        }
        return model.last.map(SharedCalculation.init)
    }

    private func formatButton(_ row: SharedCalculation, wide: Bool) -> some View {
        Button {
            typing = false
            model.sheet = .latex(row)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "textformat.superscript")
                if wide { Text("LaTeX") }
            }
            .font(.body.weight(.semibold))
            .padding(.horizontal, wide ? 16 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .fullControlArea()
        }
        .accessibilityIdentifier("OpenLaTeX")
        .accessibilityLabel("Format as LaTeX")
        .accessibilityHint("Preview, copy or share without changing your calculation")
        .keyboardShortcut("e", modifiers: [.command, .shift])
    }

    private func header(inset: CGFloat, narrow: Bool, wide: Bool) -> some View {
        HStack(spacing: 8) {
            Button { model.sheet = .notebooks } label: {
                HStack(spacing: 9) {
                    MathMark().frame(width: 30, height: 28)
                    if !narrow {
                        Text(sessions.currentSession?.name ?? "Math Zen")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.82)
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(palette.glow)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, narrow ? 0 : 10)
                .fullControlArea()
            }
            .controlGlass(responsive: true)
            .accessibilityLabel("Notebooks")
            .accessibilityValue(sessions.currentSession?.name ?? "")
            .accessibilityIdentifier("Notebooks")
            Spacer(minLength: 0)
            if narrow {
                Menu {
                    Button { model.graphing.toggle() } label: { Label(model.graphing ? "Close graph" : "Graphing calculator", systemImage: "chart.xyaxis.line") }
                    Button { model.sheet = .history } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                    Button { model.sheet = .settings } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).fullControlArea() }
                    .controlGlass(responsive: true)
                    .accessibilityLabel("Graph, history and settings")
            } else {
                if (wide || typing), let row = shareable {
                    formatButton(row, wide: wide).controlGlass(responsive: true)
                }
                Button { typing = false; model.graphing.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: model.graphing ? "rectangle.split.2x1.fill" : "chart.xyaxis.line")
                        if wide { Text(model.graphing ? "Calculator" : "Graph") }
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.glow)
                    .padding(.horizontal, wide ? 16 : 0)
                    .frame(minWidth: 44, minHeight: 44).fullControlArea()
                }
                .controlGlass(responsive: true, selected: model.graphing)
                .accessibilityIdentifier("GraphButton")
                .accessibilityLabel(model.graphing ? "Return to full calculator" : "Graphing calculator")
                .keyboardShortcut("g", modifiers: .command)
                historyAndSettings
            }
        }
        .padding(.horizontal, inset)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 48)
    }

    private var historyAndSettings: some View {
        HStack(spacing: 0) {
            Button { model.sheet = .history } label: {
                Image(systemName: "clock.arrow.circlepath").frame(width: 44, height: 44).fullControlArea()
            }
            .accessibilityLabel("History and bookmarks")
            .keyboardShortcut("y", modifiers: .command)
            .accessibilityIdentifier("History")
            Button { model.sheet = .settings } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).fullControlArea()
            }
            .accessibilityLabel("Settings")
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityIdentifier("Settings")
        }
        .font(.system(.body, weight: .medium))
        .controlGlass()
        .fixedSize()
    }

    @ViewBuilder
    private func contextLine(number: String?, latest: HistoryEntry?, compact: Bool) -> some View {
        if let error = model.error {
            Button { showingIssue = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error).font(.callout.weight(.medium)).lineLimit(compact ? 1 : 3)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .foregroundStyle(palette.error)
                .frame(minHeight: 44).fullControlArea()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("CalculationError")
            .accessibilityHint("Read the issue, edit the expression or open the library")
        } else {
            HStack(spacing: 10) {
                if model.copied {
                    Label("Copied", systemImage: "checkmark").font(.footnote.weight(.semibold))
                }
                Spacer(minLength: 0)
                if let preview = model.preview {
                    Text("≈ " + preview.displayed(places: places))
                        .font(.system(.title3, design: .rounded, weight: .medium))
                        .monospacedDigit()
                        .accessibilityLabel("Preview " + preview.displayed(places: places))
                        .accessibilityIdentifier("Preview")
                } else if let latest, number != nil {
                    Button { model.use(latest.command) } label: {
                        Text(KeypadEdit.readout(latest.command)).font(.system(.body, design: .monospaced))
                            .truncationMode(.middle).frame(minWidth: 44, minHeight: 44, alignment: .trailing).fullControlArea()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit " + latest.command)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(palette.glow)
        }
    }

    private func entryRow(number: String?, latest: HistoryEntry?, compact: Bool, width: CGFloat) -> some View {
        let readout = typing ? model.input : KeypadEdit.readout(model.input)
        let long = readout.count > 12 || (number?.count ?? 0) > 12
        let idle = model.input.isEmpty && !typing
        let placeholder = idle && latest != nil && number == nil ? "Calculate" : "0"
        let size: CGFloat = typing ? 25 : (compact ? 37 : (long ? 35 : (width >= 600 ? 65 : 56)))
        let face = (MathCLITextFont(rawValue: font) ?? .rounded).design
        return HStack(spacing: 9) {
            HStack(spacing: 0) {
                Button { typing.toggle() } label: {
                    Image(systemName: typing ? "keyboard.chevron.compact.down" : "keyboard")
                        .font(.system(size: typeSize.isAccessibilitySize ? 25 : 20, weight: .medium))
                        .frame(width: 46, height: 46).fullControlArea()
                }
                .accessibilityLabel(typing ? "Show keypad" : "Type a command")
                .keyboardShortcut("l", modifiers: .command)
                .accessibilityIdentifier("Keyboard")
                if width < 580, width >= 290, !typing, let row = shareable {
                    formatButton(row, wide: false)
                }
                if let latest, let number, width >= 305,
                   CGFloat(number.count) * size * 0.57 + (width < 580 ? 240 : 200) < width {
                    Button {
                        UIPasteboard.general.string = latest.copyText
                        model.copied = true
                        UIAccessibility.post(notification: .announcement, argument: "Result copied")
                    } label: {
                        Image(systemName: model.copied ? "checkmark" : "doc.on.doc")
                            .frame(width: 46, height: 46).fullControlArea()
                    }
                    .accessibilityIdentifier("CopyLatest")
                    .accessibilityLabel("Copy full result")
                    Button { model.history.toggleBookmark(latest) } label: {
                        Image(systemName: latest.isBookmarked ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(latest.isBookmarked ? palette.highlight : .white)
                            .frame(width: 46, height: 46).fullControlArea()
                    }
                    .accessibilityIdentifier("BookmarkLatest")
                    .accessibilityLabel(latest.isBookmarked ? "Remove bookmark" : "Bookmark result")
                }
            }
            .font(.system(size: 17, weight: .medium))
            .buttonStyle(.plain)
            .controlGlass()
            .fixedSize()
            ZStack(alignment: .trailing) {
                promptField
                    .font(.system(size: typing && model.input.isEmpty ? 17 : size, weight: .medium, design: face))
                    .multilineTextAlignment(typing ? .leading : .trailing)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit(submit)
                    .foregroundStyle(typing ? palette.readout(color) : Color.clear)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .fullControlArea()
                    .accessibilityLabel("Expression or command")
                    .accessibilityIdentifier("CalculatorInput")
                if !typing && !model.input.isEmpty {
                    // Keep the most recently entered digit on screen. The
                    // underlying field still provides selection and editing.
                    Text(String(readout.suffix(256)))
                        .font(.system(size: size, weight: .medium, design: face))
                        .foregroundStyle(palette.readout(color))
                        .lineLimit(1).minimumScaleFactor(0.48).truncationMode(.head)
                        .allowsHitTesting(false).accessibilityHidden(true)
                } else if idle {
                    if let latest, let number {
                        Button { model.sheet = .detail(latest.id) } label: {
                            Text(number)
                                .font(.system(size: size, weight: .medium, design: face))
                                .contentTransition(.numericText())
                                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: number)
                                .lineLimit(1)
                                .minimumScaleFactor(0.37)
                                .frame(minWidth: 44, minHeight: 44, alignment: .trailing).fullControlArea()
                                .foregroundStyle(palette.readout(color))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Result " + number)
                        .accessibilityIdentifier("LatestResult")
                        .contextMenu { EntryActions(entry: latest) }
                    } else {
                        Text(placeholder)
                            .font(.system(size: placeholder == "0" ? size : 22, weight: .medium, design: face))
                            .foregroundStyle(placeholder == "0" ? palette.readout(color) : .white.opacity(0.65))
                            .allowsHitTesting(false)
                    }
                }
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 48 : (width >= 600 ? 79 : 69))
            if typing {
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.headline.bold())
                        .frame(width: 44, height: 44).fullControlArea()
                        .background(palette.highlight, in: Circle())
                        .foregroundStyle(Color(rgb: 0x182126))
                }
                .buttonStyle(.plain)
                .disabled(model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(model.input.isEmpty ? 0.55 : 1)
                .accessibilityIdentifier("ExecuteButton")
                .accessibilityLabel("Calculate")
            }
        }
    }

    @ViewBuilder private var promptField: some View {
        let text = Binding(get: { model.input }, set: { model.edit($0) })
        let prompt = Text(typing ? "Expression or command" : "").foregroundColor(.white.opacity(0.68))
        if #available(iOS 18.0, *) {
            let caret = Binding<TextSelection?>(
                get: { model.selection.map { TextSelection(range: $0) } },
                set: { value in
                    if case let .selection(range) = value?.indices { model.select(range) }
                    else { model.select(nil) }
                })
            TextField("", text: text, selection: caret, prompt: prompt)
        } else {
            TextField("", text: text, prompt: prompt)
        }
    }

    private func submit() {
        if !model.input.isEmpty {
            model.submit(keypad: !typing)
            if model.error == nil { typing = false }
        } else if model.last == nil && !typing {
            model.edit("0")
            model.submit()
        }
    }

    private static let shortcuts: [(symbol: String, title: String)] = [
        ("ans", "Previous answer"), ("$", "Variable"), ("|", "Pipe"),
        ("(", "Open parenthesis"), (")", "Close parenthesis"), ("=", "Equals"),
        (",", "Comma"), ("[", "Open bracket"), ("]", "Close bracket"),
        ("^", "Power"), ("*", "Multiply"), ("/", "Divide"), ("+", "Add"), ("-", "Subtract")
    ]

    private var commandAccessories: some View {
        let stage = model.completion
        let results = suggestions ? stage.candidates(4) : []
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button { model.openCommands() } label: {
                    Label("Library", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                }
                .keyboardShortcut("k", modifiers: .command)
                .accessibilityIdentifier("OpenLibrary")
                ForEach(results) { op in
                    Button(op.name) { model.complete(op) }
                }
                ForEach(Self.shortcuts, id: \.symbol) { shortcut in
                    Button(shortcut.symbol) { model.insertSymbol(shortcut.symbol) }
                        .accessibilityLabel(shortcut.title)
                        .accessibilityIdentifier("Insert." + shortcut.symbol)
                }
            }
            .buttonStyle(SuggestionStyle())
        }
        .scrollIndicators(.hidden)
        .frame(height: 44)
    }
}

private struct SuggestionStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .font(.system(.callout, design: .monospaced, weight: .medium))
            .padding(.horizontal, 11).frame(minWidth: 44, minHeight: 44).fullControlArea()
            .foregroundStyle(palette.glow)
            .background(.white.opacity(configuration.isPressed ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct TapeView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    let latestOnDisplay: Bool
    let typing: Bool
    let inset: CGFloat
    let places: Int

    var body: some View {
        let entries = model.visible
        let rows = entries.dropFirst(latestOnDisplay ? 1 : 0)
        if entries.isEmpty && model.input.isEmpty && !typing {
            SineStarter {
                model.edit("plot sin -6 6")
                model.submit()
            }
            .padding(.vertical, 6)
            .frame(maxWidth: 740)
        } else if rows.count == 1, let entry = rows.first, case .plot(let graph) = entry.value {
            GeometryReader { space in
                plot(entry, graph: graph)
                    .frame(maxHeight: max(126, space.size.width * 0.8))
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .padding(.horizontal, inset).padding(.vertical, 6)
        } else if !rows.isEmpty {
            GeometryReader { space in
                let height = min(max(54, space.size.height - 20), max(150, space.size.height * 0.5))
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(rows.reversed()) { entry in
                                if case .plot(let graph) = entry.value {
                                    plot(entry, graph: graph).frame(height: height)
                                } else {
                                    historyLine(entry)
                                }
                            }
                            Color.clear.frame(height: 1).id("End")
                        }
                        .padding(.horizontal, inset).padding(.top, 8)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: rows.first?.id) { _, _ in scroll.scrollTo("End", anchor: .bottom) }
                }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: 14)
                        Color.white
                    }
                }
            }
        } else if !palette.contrast && !typing {
            InstrumentGrid()
                .fill(palette.glow.opacity(0.18))
                .mask(LinearGradient(colors: [.clear, .white, .white.opacity(0.7), .clear],
                                     startPoint: .top, endPoint: .bottom))
                .padding(.horizontal, inset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Color.clear
        }
    }

    private func historyLine(_ entry: HistoryEntry) -> some View {
        let value = entry.value
        let displayed = value?.summary(places: places) ?? entry.result
        return Button { model.sheet = .detail(entry.id) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    commandLabel(entry).fixedSize()
                    Spacer(minLength: 0)
                    Text(String(displayed.prefix(46))).fixedSize()
                        .font(.system(.title3, design: .rounded, weight: .medium)).monospacedDigit()
                }
                VStack(alignment: .trailing, spacing: 5) {
                    commandLabel(entry).frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(displayed.prefix(160))).lineLimit(2)
                        .font(.system(.body, design: .rounded, weight: .medium)).monospacedDigit()
                }
            }
            .lineLimit(1)
            .frame(minHeight: 44)
            .fullControlArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.command + ", result " + String(displayed.prefix(250)))
        .accessibilityIdentifier("TapeEntry")
        .contextMenu { EntryActions(entry: entry) }
    }

    private func commandLabel(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 7) {
            if entry.isBookmarked { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(palette.highlight) }
            Text(String(KeypadEdit.readout(entry.command).prefix(80))).font(.system(.subheadline, design: .monospaced))
        }
        .foregroundStyle(palette.glow)
    }

    private func plot(_ entry: HistoryEntry, graph: PlotSnapshot) -> some View {
        Button { model.sheet = .detail(entry.id) } label: {
            VStack(spacing: 5) {
                HStack {
                    commandLabel(entry)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote)
                }
                .lineLimit(1)
                ResultChart(graph: graph, miniature: true).allowsHitTesting(false)
            }
            .fullControlArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Inspect " + graph.summary)
        .accessibilityIdentifier("InspectPlot")
        .contextMenu { EntryActions(entry: entry) }
    }
}

struct EntryActions: View {
    @Environment(CalculatorViewModel.self) private var model
    let entry: HistoryEntry
    var body: some View {
        Button { model.use(entry.command) } label: { Label("Edit calculation", systemImage: "pencil") }
        Button {
            UIPasteboard.general.string = entry.copyText
            model.copied = true
        } label: { Label("Copy result", systemImage: "doc.on.doc") }
        Button { model.history.toggleBookmark(entry) } label: {
            Label(entry.isBookmarked ? "Remove bookmark" : "Bookmark", systemImage: entry.isBookmarked ? "bookmark.slash" : "bookmark")
        }
        Button { model.sheet = .share([SharedCalculation(entry)]) } label: {
            Label("Format & share", systemImage: "square.and.arrow.up")
        }
    }
}

private extension View {
    // Setting accessibilityHidden(false) on a whole keyboard also unhides its
    // decorative grid and a second copy of the readout. Leave the child
    // decisions alone whenever the panel is on screen.
    @ViewBuilder func behindFullGraph(_ hidden: Bool) -> some View {
        if #available(iOS 18.0, *) {
            accessibilityHidden(true, isEnabled: hidden)
        } else {
            accessibilityElement(children: .contain).accessibilityHidden(hidden)
        }
    }
}
