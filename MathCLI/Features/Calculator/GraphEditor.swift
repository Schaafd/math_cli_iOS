import SwiftUI

/// Numeric fields accept constants (2*pi, pi/4) as well as decimal input.
/// Never submit editor text to the command executor.
enum GraphInput {
    static func number(_ text: String) -> Double? {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.utf8.count <= 256 else { return nil }
        if let d = Double(source.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")),
           d.isFinite { return d }
        guard let node = try? Formula.parse(source), let n = try? OperationExecutor().numeric(node),
              n.isFinite else { return nil }
        return n
    }

    static func literal(_ n: Double) -> String {
        if n == 2 * Double.pi { return "2*pi" }
        if n == Double.pi { return "pi" }
        return OperationResult.number(n).argument
    }
}

struct GraphNumberField: View {
    let label: String
    @Binding var text: String
    var body: some View {
        LabeledContent(label) {
            TextField(label, text: $text)
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.done)
                .accessibilityLabel(label)
                .frame(minHeight: 44)
        }
    }
}

struct CurveEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(ProStore.self) private var store
    @State private var spec: CurveSpec
    @State private var lower: String
    @State private var upper: String
    @State private var upgrade = false
    @State private var issue: String?
    @FocusState private var focus: Int?
    @State private var lastField = 1
    @State private var firstRange: Range<String.Index>?
    @State private var secondRange: Range<String.Index>?
    let isNew: Bool
    let draft: GraphDraft
    let notebookInput: String
    let save: (CurveSpec) -> Bool

    init(spec: CurveSpec, isNew: Bool, draft: GraphDraft, notebookInput: String,
         save: @escaping (CurveSpec) -> Bool) {
        _spec = State(initialValue: spec)
        _lower = State(initialValue: GraphInput.literal(spec.lower))
        _upper = State(initialValue: GraphInput.literal(spec.upper))
        self.isNew = isNew
        self.draft = draft
        self.notebookInput = notebookInput
        self.save = save
    }

    private var permitted: Bool { draft.allows(spec, pro: store.access.pro) }
    private var editingSecond: Bool { spec.mode == .parametric && lastField == 2 }
    private var variables: [String] {
        VariableStore.shared.getAllVariableNames().filter { name in
            name != "ans" && VariableStore.shared.get(name: name)?.scalar != nil
        }
    }
    private var functions: [UserFunction] { FunctionRegistry.shared.getAllFunctions().filter { $0.parameters.count == 1 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                Picker("Curve type", selection: $spec.mode) {
                    ForEach(CurveMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.segmented).accessibilityIdentifier("CurveType")
                if permitted {
                    equationBox
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(palette.quiet)
                    }
                    if spec.mode != .cartesian {
                        VStack(spacing: 3) {
                            GraphNumberField(label: "Start " + spec.mode.symbol, text: $lower)
                            Divider()
                            GraphNumberField(label: "End " + spec.mode.symbol, text: $upper)
                        }
                        .padding(.horizontal, 12)
                        .background(palette.key, in: RoundedRectangle(cornerRadius: 18))
                    }
                    if !spec.expression.isEmpty && (spec.mode != .parametric || !spec.secondary.isEmpty) {
                        preview
                    }
                    templates
                    colors
                    Text("Angles use radians. Use a and b for sliders or $name for a saved value. You can type 2x, x^2, sin(x) or a saved function such as wave(x).")
                        .font(.footnote).foregroundStyle(palette.quiet)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        LockLabel()
                        Text("Plot \(spec.mode == .polar ? "a radius for each angle" : "x and y as functions of time").")
                            .font(.title3.weight(.semibold))
                        Text("Pro includes six curves and all three graph types. Your current equation stays here.")
                            .foregroundStyle(palette.quiet)
                        Button("See Pro options") { upgrade = true }
                            .instrumentAction()
                    }
                    .padding(.vertical)
                }
            }
            .padding(16)
            .frame(maxWidth: 620)
        }
        .background(palette.deck.ignoresSafeArea())
        .navigationTitle(isNew ? "Add curve" : "Edit curve")
        .navigationDestination(isPresented: $upgrade) { UpgradeView() }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focus) { _, value in if let value { lastField = value } }
        .onChange(of: spec) { _, _ in issue = nil }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Plot" : "Save") { commit() }
                    .accessibilityIdentifier("SaveCurve")
                    .disabled(!permitted || spec.expression.isEmpty || (spec.mode == .parametric && spec.secondary.isEmpty))
            }
        }
    }

    private var equationBox: some View {
        VStack(alignment: .leading, spacing: 2) {
            field(spec.mode == .cartesian ? "y" : (spec.mode == .polar ? "r" : "x"),
                  text: $spec.expression, number: 1, range: $firstRange)
            if spec.mode == .parametric {
                Divider()
                field("y", text: $spec.secondary, number: 2, range: $secondRange)
            }
            Divider()
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    let keys = [spec.mode.symbol, "^", "(", ")", "×", "/", "sin(", "cos(", "π", "sqrt(", "a", "b", "abs(", "ln(", "exp(", ","]
                    ForEach(keys, id: \.self) { key in
                        Button { insert(key) } label: {
                            Text(key == "sqrt(" ? "√" : key)
                                .font(.system(.body, design: .rounded, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .background(palette.symbolKey, in: RoundedRectangle(cornerRadius: 13))
                                .fullControlArea()
                        }
                        .accessibilityLabel(key == "^" ? "Power" : key)
                    }
                }.padding(.vertical, 7)
            }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(palette.key, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            if focus != nil {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(palette.tint, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private func field(_ label: String, text: Binding<String>, number: Int,
                                     range: Binding<Range<String.Index>?>) -> some View {
        HStack(spacing: 10) {
            Text(label + " =").foregroundStyle(GraphInk.color(spec.color, night: palette.night))
            Group {
                if #available(iOS 18.0, *) {
                    let caret = Binding<TextSelection?>(
                        get: { range.wrappedValue.flatMap { Self.valid($0, in: text.wrappedValue) ? TextSelection(range: $0) : nil } },
                        set: { selection in
                            if case .selection(let r) = selection?.indices { range.wrappedValue = r }
                            else { range.wrappedValue = nil }
                        })
                    TextField("Expression", text: text, selection: caret)
                } else { TextField("Expression", text: text) }
            }
            .focused($focus, equals: number).textInputAutocapitalization(.never)
            .autocorrectionDisabled().keyboardType(.asciiCapable)
            .submitLabel(.done)
            .onSubmit { focus = nil }
            .frame(minHeight: 44)
            .accessibilityLabel(label + " equation")
            .accessibilityIdentifier(number == 1 ? "CurveExpression" : "CurveSecondExpression")
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = ""; range.wrappedValue = nil; focus = number } label: {
                    Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(palette.quiet)
                        .frame(width: 44, height: 44).fullControlArea()
                }.accessibilityLabel("Clear \(label) equation")
            }
        }
        .font(.system(.title3, design: .monospaced, weight: .medium))
        .frame(minHeight: 52)
        // Tapping the prefix or padding should focus that equation. Leave
        // caret positioning and text selection to the native field.
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            if focus != number { focus = number }
        })
    }

    private static func valid(_ range: Range<String.Index>, in text: String) -> Bool {
        range.lowerBound >= text.startIndex && range.upperBound <= text.endIndex &&
            String.Index(range.lowerBound, within: text) != nil && String.Index(range.upperBound, within: text) != nil
    }

    private func insert(_ token: String) {
        let text = editingSecond ? $spec.secondary : $spec.expression
        let selection = editingSecond ? $secondRange : $firstRange
        let old = text.wrappedValue
        let r = selection.wrappedValue.flatMap { Self.valid($0, in: old) ? $0 : nil } ?? old.endIndex..<old.endIndex
        let before = String(old[..<r.lowerBound])
        let after = String(old[r.upperBound...])
        let term = token.first.map { $0.isLetter || $0 == "$" || $0 == "(" } ?? false
        let product = before.last.map { $0.isLetter || $0.isNumber || $0 == ")" } ?? false
        let prefix = before + (term && product ? "*" : "") + token
        let value = prefix + after
        guard value.utf8.count <= 1024 else { issue = "Shorten the equation first."; return }
        selection.wrappedValue = nil
        text.wrappedValue = value
        let caret = value.index(value.startIndex, offsetBy: prefix.count, limitedBy: value.endIndex) ?? value.endIndex
        selection.wrappedValue = caret..<caret
        focus = editingSecond ? 2 : 1
    }

    private func validated() throws -> CurveSpec {
        var next = spec
        if next.mode != .cartesian {
            guard let l = GraphInput.number(lower), let r = GraphInput.number(upper), r > l, r - l <= 1e9 else {
                throw OperationError.invalidValue("The parameter end must exceed the start. Try 0 to 2*pi.")
            }
            next.lower = l
            next.upper = r
        }
        next.visible = true
        next.expression = next.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        next.secondary = next.mode == .parametric ? next.secondary.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return next
    }

    @ViewBuilder private var preview: some View {
        if let next = try? validated(), let curve = try? GraphCurve(next, a: draft.a, b: draft.b) {
            let points = curve.samples(in: draft.window, count: 240)
            let fitted = draft.window.fit(points, bothAxes: next.mode != .cartesian, aspect: 2.5) ?? draft.window
            GraphPaper(window: fitted, lines: [GraphLine(curve: curve, points: curve.samples(in: fitted, count: 320))],
                       selected: next.id, labels: false)
                .frame(height: 134).background(palette.screen).clipShape(RoundedRectangle(cornerRadius: 20))
                .accessibilityElement(children: .ignore).accessibilityLabel("Preview of " + next.definition)
        }
    }

    private func commit() {
        do {
            let next = try validated()
            _ = try GraphCurve(next, a: draft.a, b: draft.b)
            guard save(next) else { upgrade = true; return }
            dismiss()
        } catch { issue = error.localizedDescription; focus = nil }
    }

    private var templates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Start with").font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if !functions.isEmpty || !variables.isEmpty {
                        Menu {
                            ForEach(functions, id: \.name) { item in
                                Button(item.name + "(\(spec.mode.symbol))") { insert(item.name + "(\(spec.mode.symbol))") }
                            }
                            ForEach(variables, id: \.self) { name in Button("$" + name) { insert("$" + name) } }
                        } label: { chip("Notebook") }
                    }
                    if !notebookInput.isEmpty, spec.mode == .cartesian,
                       (try? GraphCurve(CurveSpec(expression: notebookInput))) != nil {
                        Button { apply(notebookInput) } label: { chip("Current draft") }
                    }
                    switch spec.mode {
                    case .cartesian:
                        template("Line", "a*x+b")
                        template("Parabola", "x^2-1")
                        template("Wave", "a*sin(x+b)")
                        template("Reciprocal", "1/x")
                        template("Bell", "exp(-x^2/2)")
                    case .polar:
                        template("Rose", "3*cos(5θ)")
                        template("Heart", "2-2*sin(θ)")
                        template("Spiral", "θ/2")
                    case .parametric:
                        template("Orbit", "3*cos(t)", "2*sin(t)")
                        template("Lissajous", "3*sin(3t)", "2*sin(2t)")
                        template("Heart", "16*sin(t)^3", "13*cos(t)-5*cos(2t)-2*cos(3t)-cos(4t)")
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    private func apply(_ x: String, _ y: String = "") {
        firstRange = nil; secondRange = nil
        spec.expression = x
        spec.secondary = y
        focus = nil
    }

    private func template(_ name: String, _ x: String, _ y: String = "") -> some View {
        Button { apply(x, y) } label: { chip(name) }
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
            .padding(.horizontal, 14).frame(minHeight: 44).background(palette.key, in: Capsule()).fullControlArea()
    }

    private var colors: some View {
        let names = ["Mint", "Orange", "Violet", "Blue", "Rose", "Lime"]
        return ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(names.indices, id: \.self) { index in
                    Button { spec.color = index } label: {
                        Circle().fill(GraphInk.color(index, night: palette.night))
                            .frame(width: 32, height: 32)
                            .overlay {
                                if spec.color == index { Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(palette.night ? .black : .white) }
                            }
                            .frame(width: 44, height: 44).fullControlArea()
                    }
                    .accessibilityLabel(names[index])
                    .accessibilityAddTraits(index == spec.color ? .isSelected : [])
                }
            }
        }.scrollIndicators(.hidden)
    }
}

struct GraphBounds: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var window: GraphWindow
    @Binding var grid: Bool
    @Binding var labels: Bool
    let aspect: Double
    @State private var values: [String] = []
    @State private var issue = false

    var body: some View {
        Form {
            if values.count == 4 {
                Section("Horizontal") {
                    GraphNumberField(label: "Minimum x", text: $values[0])
                    GraphNumberField(label: "Maximum x", text: $values[1])
                }
                Section("Vertical") {
                    GraphNumberField(label: "Minimum y", text: $values[2])
                    GraphNumberField(label: "Maximum y", text: $values[3])
                }
            }
            if issue { Text("Use increasing bounds. Keep values within ±10¹² and choose a wider range for large numbers.") }
            Section {
                Toggle("Grid", isOn: $grid)
                Toggle("Axis labels", isOn: $labels)
                Button("Equal axis scale") {
                    guard let w = parsed() else { issue = true; return }
                    let y = (w.yMin + w.yMax) / 2
                    values[2] = GraphInput.literal(y - w.width / (2 * aspect))
                    values[3] = GraphInput.literal(y + w.width / (2 * aspect))
                }
                Button("Trigonometric window") { values = ["-2*pi", "2*pi", "-2", "2"] }
                Button("Standard window") { values = ["-10", "10", "-10", "10"] }
            } footer: { Text("Constants and expressions such as pi/2 work in all four fields.") }
        }
        .navigationTitle("Graph window")
        .onAppear {
            if values.isEmpty {
                values = [window.xMin, window.xMax, window.yMin, window.yMax].map { GraphInput.literal($0) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") {
                    guard let w = parsed() else { issue = true; return }
                    window = w
                    dismiss()
                }.accessibilityIdentifier("ApplyWindow")
            }
        }
    }

    private func parsed() -> GraphWindow? {
        let n = values.compactMap { GraphInput.number($0) }
        guard n.count == 4 else { return nil }
        let w = GraphWindow(xMin: n[0], xMax: n[1], yMin: n[2], yMax: n[3])
        return w.valid ? w : nil
    }
}
