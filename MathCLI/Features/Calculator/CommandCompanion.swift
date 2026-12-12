import SwiftUI

/// Complete only the current pipeline stage. Replacing an earlier expression or
/// concatenating a name with an operand would change the calculation.
struct CommandCompletion {
    let prefix: String
    let fragment: String
    let acceptsName: Bool

    init(_ text: String) {
        if let split = text.lastIndex(of: "|") {
            prefix = text[...split].trimmingCharacters(in: .whitespaces) + " "
            fragment = String(text[text.index(after: split)...].drop(while: \.isWhitespace))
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
