import SwiftUI

/// Complete only the current pipeline stage. Replacing an earlier expression or
/// concatenating a name with an operand would change the calculation.
struct CommandCompletion {
    let prefix: String
    let fragment: String
    let acceptsName: Bool

    init(_ text: String) {
        // Quoted formulas and scripts can themselves contain pipes.
        // Complete only a real command boundary, even for nested examples.
        if text.contains("|"), let parts = try? CommandText.split(text, separator: "|"),
           parts.count > 1, let last = parts.last {
            prefix = parts.dropLast().joined(separator: " | ") + " | "
            fragment = last + (!last.isEmpty && text.last?.isWhitespace == true ? " " : "")
        } else {
            prefix = ""
            fragment = String(text.drop(while: \.isWhitespace))
        }
        acceptsName = fragment.isEmpty || CommandText.valid(fragment)
    }

    var command: String {
        String(fragment.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
    }

    func inserting(_ op: CalculatorOperation) -> String {
        prefix + op.name + (op.arguments.isEmpty ? "" : " ")
    }

    func candidates(_ limit: Int) -> [CalculatorOperation] {
        guard acceptsName, !fragment.isEmpty, fragment.count <= 80 else { return [] }
        return OperationRegistry.shared.searchOperations(query: fragment).prefix(limit).map(\.1)
    }

    static func pins(_ stored: String) -> [CalculatorOperation] {
        let names = (try? JSONDecoder().decode([String].self, from: Data(stored.utf8))) ?? []
        return names.compactMap { OperationRegistry.shared.getOperation(name: $0) }
    }
}

/// The companion uses the second half of a wide window while typing. It
/// offers real examples and the current notebook's values without navigation.
struct CommandCompanion: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @AppStorage("pinnedCommands") private var saved = ""
    @AppStorage("enableSuggestions") private var suggestions = true
    private let registry = OperationRegistry.shared

    var body: some View {
        let draft = CommandCompletion(model.input)
        let commands = suggestions ? draft.candidates(6) : []
        let pins = CommandCompletion.pins(saved)
        let variables = VariableStore.shared.getAllVariables()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if suggestions, let ref = registry.references[draft.command], !draft.acceptsName {
                    title("Usage", icon: "text.cursor")
                    Text(ref.usage).font(.system(.callout, design: .monospaced))
                        .foregroundStyle(palette.glow)
                    Text(ref.help).font(.callout)
                }
                if !commands.isEmpty {
                    title("Suggestions", icon: "text.magnifyingglass")
                    ForEach(commands) { op in
                        option(op.name, note: registry.references[op.name]?.usage ?? op.help) {
                            model.edit(draft.inserting(op))
                        }
                    }
                }
                if !variables.isEmpty {
                    title("Memory", icon: "tray.full")
                    ForEach(variables.keys.sorted().prefix(8), id: \.self) { key in
                        if let value = variables[key] {
                            option(key, note: value.summary(places: 10)) { model.insertVariable(key) }
                        }
                    }
                }
                if draft.fragment.isEmpty {
                    if !pins.isEmpty {
                        title("Pinned", icon: "pin")
                        ForEach(pins) { op in
                            option(op.name, note: registry.references[op.name]?.usage ?? op.help) {
                                model.edit(draft.inserting(op))
                            }
                        }
                    } else if suggestions {
                        title("Examples", icon: "function")
                        CommandExamples()
                    }
                }
                Button { model.sheet = .memory } label: {
                    Label("Notebook memory", systemImage: "tray.full").frame(minHeight: 44)
                }
                Button { model.sheet = .recipes } label: {
                    Label("Recipes", systemImage: "square.stack.3d.up").frame(minHeight: 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .scrollDismissesKeyboard(.never)
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(.white)
        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityIdentifier("Companion")
    }

    private func title(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.headline.weight(.semibold))
    }

    private func option(_ name: String, note: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(.body, design: .monospaced, weight: .medium)).foregroundStyle(palette.glow)
                Text(String(note.prefix(120))).font(.subheadline).lineLimit(2)
                    .foregroundStyle(.white.opacity(0.83))
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Insert at the calculator prompt")
    }
}

struct CommandExamples: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    private let examples = ["add 2 3 | multiply 4", "radius = 12", "plot sin -6 6"]
    var body: some View {
        let stage = CommandCompletion(model.input)
        let options = stage.prefix.isEmpty ? examples : ["multiply 4", "divide 2", "sqrt"]
        VStack(alignment: .leading, spacing: 0) {
            ForEach(options, id: \.self) { text in
                Button { model.edit(stage.prefix + text) } label: {
                    HStack {
                        Text(text).font(.system(.callout, design: .monospaced, weight: .medium))
                            .minimumScaleFactor(0.8).lineLimit(1)
                        Spacer(minLength: 6)
                        Image(systemName: "arrow.down.left").font(.footnote)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Insert example")
            }
        }
        .foregroundStyle(palette.glow)
        .buttonStyle(.plain)
    }
}

/// The intermediate values are read-only. They leave ans, the tape and
/// notebook storage untouched until the user submits the entire expression.
struct PipelinePreview: View {
    @Environment(\.palette) private var palette
    let steps: [OperationExecutor.PreviewStep]
    let places: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").accessibilityHidden(true)
                    Text("Live preview").accessibilityIdentifier("Preview")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.glow)
                .padding(.bottom, 14)
                ForEach(steps.indices, id: \.self) { index in
                    let step = steps[index]
                    let last = index == steps.indices.last
                    HStack(spacing: 14) {
                        Circle()
                            .fill(last ? palette.highlight : palette.glow)
                            .frame(width: 8, height: 8)
                            .background(Circle().fill((last ? palette.highlight : palette.glow).opacity(0.14)).padding(-5))
                            .accessibilityHidden(true)
                        Text(step.command)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(step.result.summary(places: places))
                            .font(.system(.title2, design: .rounded, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                            .accessibilityIdentifier("StepResult." + String(index))
                    }
                    .frame(minHeight: 45)
                    .background(alignment: .leading) {
                        VStack(spacing: 0) {
                            Rectangle().fill(index == 0 ? Color.clear : palette.glow.opacity(0.30))
                            Color.clear.frame(height: 18)
                            Rectangle().fill(last ? Color.clear : palette.glow.opacity(0.30))
                        }.frame(width: 1).offset(x: 3.5)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: 530, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}
