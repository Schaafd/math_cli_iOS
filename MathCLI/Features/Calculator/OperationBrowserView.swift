import SwiftUI
import UniformTypeIdentifiers

struct OperationBrowserView: View {
    enum Page: String, CaseIterable { case commands = "Commands", memory = "Memory", recipes = "Recipes" }
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page = Page.commands
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var category: OperationCategory?
    @AppStorage("pinnedCommands") private var saved = ""
    private let registry = OperationRegistry.shared
    private let reference: String?

    init(reference: String? = nil) {
        self.reference = reference
    }

    private var pinned: [CalculatorOperation] {
        CommandCompletion.pins(saved)
    }

    private var results: [CalculatorOperation] {
        let candidates = query.isEmpty ? registry.sorted : registry.libraryMatches(query)
        if let category { return candidates.filter { $0.category == category } }
        return candidates
    }

    var body: some View {
        // A Spotlight result has already identified one command. Reuse its
        // guide directly, without running the example or changing the draft.
        if let reference, let command = registry.getOperation(name: reference) {
            guide(command)
        } else {
            library
        }
    }

    private var library: some View {
        VStack(spacing: 0) {
            Picker("Library", selection: $page) {
                ForEach(Page.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 8)
            .accessibilityIdentifier("LibraryPages")
            switch page {
            case .commands: commandList
            case .memory: MemoryView()
            case .recipes: RecipesView()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Library")
        .onAppear {
            if !model.commandFilter.isEmpty {
                query = model.commandFilter
                model.commandFilter = ""
            }
        }
    }

    private var commandList: some View {
        let items = results
        let favorites = pinned
        let label = items.count == 1 ? "1 match" : "\(items.count) matches"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.quiet)
                    TextField("Search \(registry.count) commands", text: $query)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($searching)
                        .submitLabel(.search)
                        .onSubmit { searching = false }
                        .accessibilityIdentifier("SearchCommands")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(palette.quiet)
                                .frame(width: 44, height: 44).fullControlArea()
                        }.accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                Menu {
                    Picker("Category", selection: $category) {
                        Text("All categories").tag(Optional<OperationCategory>.none)
                        ForEach(registry.getAvailableCategories(), id: \.self) { item in
                            Text(item.rawValue).tag(Optional(item))
                        }
                    }
                } label: {
                    Image(systemName: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.title2).frame(width: 44, height: 44).fullControlArea()
                }.accessibilityLabel("Filter by category")
            }
            .padding(.horizontal)
            .padding(.top, 4)
            if let category {
                Button { self.category = nil } label: {
                    Label(category.rawValue, systemImage: "xmark.circle.fill")
                        .font(.callout.weight(.medium)).frame(minHeight: 44).fullControlArea()
                }
            }
            if items.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List {
                    if query.isEmpty && category == nil {
                        if !favorites.isEmpty {
                            Section("Pinned") {
                                ForEach(favorites) { command in commandRow(command, pinned: true, featured: true) }
                            }
                        } else {
                            Section("Start here") {
                                ForEach(["mean", "plot", "set"].compactMap { registry.getOperation(name: $0) }) { command in
                                    commandRow(command, pinned: false, featured: true)
                                }
                            }
                        }
                    }
                    Section(query.isEmpty && category == nil ? "All commands" : label) {
                        ForEach(items) { command in
                            commandRow(command, pinned: favorites.contains { $0.name == command.name })
                        }
                    }
                }
                .listSectionSpacing(16)
                .contentMargins(.top, 12)
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private func guide(_ command: CalculatorOperation) -> some View {
        CommandGuide(command: command, reference: registry.references[command.name],
                     togglePin: { toggle(command) }, pinned: pinned.contains { $0.name == command.name })
    }

    private func commandRow(_ command: CalculatorOperation, pinned: Bool, featured: Bool = false) -> some View {
        let ref = registry.references[command.name]
        return NavigationLink {
            guide(command)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(command.name)
                        .font(.system(.body, design: .monospaced, weight: .semibold))
                        .foregroundStyle(palette.tint)
                        .fixedSize(horizontal: false, vertical: true)
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(palette.tint).accessibilityLabel("Pinned")
                    }
                }
                Text(ref?.help ?? command.help).font(.subheadline).foregroundStyle(palette.quiet)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            .padding(.vertical, 5)
        }
        .accessibilityIdentifier((featured ? "Featured." : "Command.") + command.name)
        .swipeActions {
            Button { toggle(command) } label: {
                Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
            }.tint(palette.tint)
        }
    }

    private func toggle(_ command: CalculatorOperation) {
        var names = pinned.map(\.name)
        if names.contains(command.name) { names.removeAll { $0 == command.name } }
        else { names.append(command.name) }
        if let data = try? JSONEncoder().encode(names) { saved = String(decoding: data, as: UTF8.self) }
    }
}

private struct CommandGuide: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    let command: CalculatorOperation
    let reference: CommandReference?
    let togglePin: () -> Void
    let pinned: Bool

    var body: some View {
        let stage = CommandCompletion(model.input)
        let replacing = !stage.fragment.isEmpty && !stage.acceptsName
        Form {
            Section(command.category.rawValue) {
                Text(reference?.help ?? command.help)
                Text(reference?.usage ?? command.name)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .foregroundStyle(palette.tint)
                if let next = model.continuation(for: command) {
                    Button {
                        model.use(next, type: next.hasSuffix(" "))
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(model.input.isEmpty ? "Use previous answer" : "Continue calculation",
                                  systemImage: "arrow.turn.down.right")
                            Text(next).font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(palette.quiet).lineLimit(2).truncationMode(.middle)
                        }.padding(.vertical, 3)
                    }
                    .accessibilityIdentifier("ContinueCommand")
                }
                Button {
                    model.use(stage.inserting(command), type: true)
                } label: {
                    Label(replacing ? (stage.prefix.isEmpty ? "Replace calculation" : "Replace last step") : "Insert command",
                          systemImage: "text.cursor")
                }
                .accessibilityIdentifier("InsertCommand")
            }
            if let example = reference?.example, !example.isEmpty {
                Section {
                    Text(example).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Button {
                        model.use(example)
                    } label: { Label("Use example", systemImage: "arrow.down.left.square") }
                    .accessibilityIdentifier("UseExample")
                } header: { Text("Example") } footer: {
                    Text(model.input.isEmpty
                         ? "Opens in the calculator. Edit the values or press equals to run."
                         : "Replaces the entire draft. Press equals to run the example.")
                    .foregroundStyle(palette.quiet)
                }
            }
            Section {
                Button(action: togglePin) {
                    Label(pinned ? "Unpin command" : "Pin command", systemImage: pinned ? "pin.slash" : "pin")
                }.accessibilityIdentifier("PinCommand")
            }
        }
        .navigationTitle(command.name)
    }
}

struct MemoryView: View {
    @Environment(\.palette) private var palette
    @Environment(CalculatorViewModel.self) private var model
    @AppStorage("decimalPlaces") private var places = 10
    @State private var picker = false
    @State private var issue: String?
    @State private var tableNames = TableLibrary.shared.names
    private let variables = VariableStore.shared
    private let functions = FunctionRegistry.shared
    var body: some View {
        List {
            Section {
                ForEach(variables.getAllVariableNames(), id: \.self) { key in
                    if let value = variables.get(name: key) {
                        Button {
                            model.insertVariable(key)
                            model.sheet = nil
                        } label: {
                            let shared = variables.isShared(key)
                            let display = String(value.summary(places: places).prefix(100))
                            // List styles can pull the icon out of a nested Label.
                            // Keep the symbol separate when measuring the two texts.
                            HStack(spacing: 12) {
                                Image(systemName: shared ? "globe" : (key == "ans" ? "equal.circle" : "x.squareroot"))
                                    .frame(width: 24).accessibilityHidden(true)
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 0) {
                                        variableName(key).fixedSize()
                                        Spacer(minLength: 12)
                                        variableValue(display).fixedSize()
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        variableName(key).fixedSize(horizontal: false, vertical: true)
                                        variableValue(display).lineLimit(3)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(key), \(value.summary(places: places))")
                        .accessibilityHint(variables.isShared(key) ? "Shared across notebooks. Insert in the calculator." : "Insert in the calculator.")
                        .accessibilityIdentifier("Variable." + key)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = value.copyText
                            } label: { Label("Copy value", systemImage: "doc.on.doc") }
                            Button {
                                UIPasteboard.general.string = key == "ans" ? key : "$" + key
                            } label: { Label("Copy reference", systemImage: "textformat") }
                        }
                    }
                }
                Button { model.use("radius = 12", type: true) } label: { Label("Define a variable", systemImage: "plus") }
            } header: { Text("Variables") } footer: {
                Text("Tap a name to use it. Ans holds the last answer. To save a result here, tap it in the calculator and choose Save as variable.")
                    .foregroundStyle(palette.quiet)
            }
            Section {
                ForEach(functions.getAllFunctions(), id: \.name) { function in
                    FunctionRow(function: function)
                }
                Button { model.use("def double x = multiply $x 2", type: true) } label: { Label("Define a function", systemImage: "plus") }
            } header: { Text("Functions") }
            Section {
                ForEach(tableNames, id: \.self) { name in
                    Button { model.use("data_info \"\(name)\"") } label: {
                        Label(name, systemImage: "tablecells")
                    }
                    .accessibilityIdentifier("Table." + name)
                }
                Button { picker = true } label: { Label("Open CSV or JSON table", systemImage: "folder") }
                Button {
                    let csv = "city,day,units,cost\nA,Mon,2,5\nB,Tue,4,8\nA,Tue,6,13\nB,Mon,8,16\n"
                    load(Data(csv.utf8), name: "measures", format: "csv")
                } label: { Label("Load example data", systemImage: "tablecells.badge.ellipsis") }
                .accessibilityIdentifier("SampleTable")
            } header: { Text("Tables") } footer: {
                Text("Tables stay in this notebook until you close the app. Use save_data to keep a copy in Files.")
                    .foregroundStyle(palette.quiet)
            }
        }
        .contentMargins(.top, 10)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.commaSeparatedText, .json]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let name = url.deletingPathExtension().lastPathComponent
                load(try WorkspaceFiles.read(url), name: name, format: url.pathExtension)
            } catch { issue = error.localizedDescription }
        }
        .alert("Can’t open table", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private func variableName(_ key: String) -> some View {
        Text(verbatim: key)
            .font(.system(.body, design: .monospaced, weight: .medium))
    }

    private func variableValue(_ text: String) -> some View {
        Text(text).font(.system(.body, design: .rounded, weight: .medium))
            .monospacedDigit().foregroundStyle(Color.primary)
    }

    private func load(_ data: Data, name: String, format: String) {
        let base = String(name.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
        var label = base
        var index = 2
        while tableNames.contains(label) { label = base + "_\(index)"; index += 1 }
        do {
            let frame = try DataFrame.read(data, format: format)
            try TableLibrary.shared.store(frame, as: label)
            tableNames = TableLibrary.shared.names
        } catch { issue = error.localizedDescription }
    }
}

private struct FunctionRow: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var copied = false
    let function: UserFunction

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.use(function.name + (function.parameters.isEmpty ? "" : " "), type: true)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(function.name)(\(function.parameters.joined(separator: ", ")))")
                        .font(.system(.body, design: .monospaced))
                    Text(function.body).font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(palette.quiet)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("Function." + function.name)
            .accessibilityHint("Start a calculation with this function.")
            Button {
                UIPasteboard.general.string = function.definitionCommand
                copied = true
                UIAccessibility.post(notification: .announcement, argument: "Definition copied")
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Copy definition of " + function.name)
            .accessibilityIdentifier("CopyFunction." + function.name)
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.3))
                if !Task.isCancelled { copied = false }
            }
        }
        .buttonStyle(.borderless)
    }
}
