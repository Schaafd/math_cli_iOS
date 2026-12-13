import SwiftUI
import UniformTypeIdentifiers

struct NotebookList: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var editing: Session?
    @State private var title = ""
    @State private var prompt = false
    @State private var deleting: Session?
    @State private var importing = false
    @State private var exporting = false
    @State private var document: MathCLITextDocument?
    @State private var format = UTType.json
    @State private var fileName = "Math Zen"
    @State private var issue: String?

    var body: some View {
        List {
            Section {
                Button {
                    title = ""
                    editing = nil
                    prompt = true
                } label: { Label("New notebook", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("NewNotebook")
            }
            Section {
                NavigationLink {
                    DriveSettings(drive: sessions.drive)
                } label: {
                    Label {
                        LabeledContent("iCloud Drive", value: sessions.drive.issue != nil ? "Check sync" :
                            sessions.drive.connected ? (sessions.drive.account.signedIn ? "On" : "Paused") : "Set up")
                    } icon: { Image(systemName: sessions.drive.issue == nil ? "icloud" : "exclamationmark.icloud") }
                }.accessibilityIdentifier("DriveSettings")
            }
            Section("Open") {
                ForEach(sessions.sessions.filter(\.isActive)) { item in row(item) }
            }
            if sessions.sessions.contains(where: { !$0.isActive }) {
                Section("Closed") {
                    ForEach(sessions.sessions.filter { !$0.isActive }) { item in row(item) }
                }
            }
            Section {
                Button { importing = true } label: { Label("Import notebook", systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("ImportNotebook")
                if let session = sessions.currentSession {
                    Menu {
                        Button("Terminal session · JSON") { export([session], terminal: true) }
                        if !VariableStore.shared.getPersistentVariableNames().isEmpty ||
                            !FunctionRegistry.shared.sharedDefinitions.isEmpty {
                            Button("Terminal with shared values · JSON") {
                                export([session], terminal: true, includeShared: true)
                            }
                        }
                        Button("Notebook archive · JSON") { export([session]) }
                        Button("Readable notes · Markdown") { export([session], markdown: true) }
                    } label: { Label("Export current notebook", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("ExportNotebook")
                }
                Button { export(sessions.sessions) } label: { Label("Back up all notebooks", systemImage: "archivebox") }
            } header: { Text("Files") } footer: {
                Text("Open a terminal session or an iPhone archive as a new notebook. Saved commands never run on import. Both formats include history, bookmarks, local variables and functions. Archives also keep drafts.")
                    .foregroundStyle(palette.quiet)
            }
        }
        .navigationTitle("Notebooks")
        .alert(editing == nil ? "New notebook" : "Rename notebook", isPresented: $prompt) {
            TextField("Notebook name", text: $title).accessibilityIdentifier("NotebookTitle")
            Button("Cancel", role: .cancel) {}
            Button(editing == nil ? "Create" : "Rename") {
                if let editing { sessions.renameSession(editing, newName: title) }
                else { sessions.createSession(name: title); model.sheet = nil }
            }
        }
        .confirmationDialog("Delete this notebook?", isPresented: Binding(
            get: { deleting != nil }, set: { _ in deleting = nil }), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete \(item.name)", role: .destructive) { sessions.deleteSession(item) }
        } message: { _ in Text(sessions.drive.connected ? "This also deletes its history and memory on connected devices." : "Its history, bookmarks, local variables and functions will be deleted permanently.") }
        .fileExporter(isPresented: $exporting, document: document, contentType: format, defaultFilename: fileName) { result in
            if case .failure(let error) = result { issue = error.localizedDescription }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let permitted = url.startAccessingSecurityScopedResource()
                defer { if permitted { url.stopAccessingSecurityScopedResource() } }
                try NotebookTransfer.restore(WorkspaceFiles.read(url, limit: NotebookTransfer.byteLimit), to: sessions)
                model.sheet = nil
            } catch { issue = error.localizedDescription }
        }
        .alert("File error", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private func row(_ session: Session) -> some View {
        let active = sessions.currentSession?.id == session.id
        return HStack(spacing: 8) {
            Button {
                sessions.switchToSession(session)
                model.sheet = nil
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: active ? "checkmark.circle.fill" : "book.closed")
                        .font(.title3).foregroundStyle(active ? palette.tint : palette.quiet)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.name).font(.headline).lineLimit(2)
                        Text("\(session.entries.count) saved · \(session.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(palette.quiet)
                    }
                    Spacer(minLength: 0)
                }.fullControlArea()
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? [.isSelected] : [])
            .accessibilityIdentifier("Notebook." + session.name)
            Menu {
                Button {
                    editing = session
                    title = session.name
                    prompt = true
                } label: { Label("Rename", systemImage: "pencil") }
                Button { export([session]) } label: { Label("Export archive", systemImage: "square.and.arrow.up") }
                if session.isActive {
                    Button { sessions.closeSession(session) } label: { Label("Close notebook", systemImage: "book.closed") }
                }
                Button(role: .destructive) { deleting = session } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44).fullControlArea()
            }
            .accessibilityLabel("Options for " + session.name)
        }.padding(.vertical, 4)
    }

    private func export(_ items: [Session], markdown: Bool = false, terminal: Bool = false, includeShared: Bool = false) {
        do {
            let name = items.count == 1 ? items[0].name : "Math Zen notebooks"
            let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            fileName = String(clean.prefix(80)) + (markdown ? ".md" : ".json")
            format = markdown ? .plainText : .json
            if terminal, let first = items.first {
                let data = try NotebookTransfer.terminal(first, includeShared: includeShared).encoded()
                document = MathCLITextDocument(text: String(decoding: data, as: UTF8.self))
            } else {
                document = markdown ? makeMathCLIMarkdownDocument(from: items) : try makeMathCLIJSONDocument(from: items, selected: sessions.currentSession?.id)
            }
            exporting = true
        } catch { issue = error.localizedDescription }
    }
}

struct HistoryView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var query = ""
    @State private var bookmarksOnly = false
    @State private var deleting: UUID?
    @State private var sharing: [SharedCalculation]?

    var body: some View {
        let history = model.history
        let results = history.searchHistory(query: query).filter { !bookmarksOnly || $0.isBookmarked }
        List {
            Section {
                Picker("Filter", selection: $bookmarksOnly) {
                    Text("Recent").tag(false)
                    Text("Bookmarks").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if !results.isEmpty || !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    if !results.isEmpty {
                        Button {
                            sharing = results.reversed().map { SharedCalculation($0) }
                        } label: {
                            Label(bookmarksOnly ? "Share bookmarks" : (query.isEmpty ? "Share history" : "Share search results"),
                                  systemImage: "square.and.arrow.up")
                        }.accessibilityIdentifier("ShareHistory")
                    }
                    if !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { sharing = [SharedCalculation(expression: model.input)] } label: {
                            Label("Format draft equation", systemImage: "textformat")
                        }.accessibilityIdentifier("ShareDraft")
                    }
                }
            }
            if results.isEmpty {
                ContentUnavailableView {
                    Label(bookmarksOnly ? "No bookmarks" : "No calculations", systemImage: bookmarksOnly ? "bookmark" : "clock")
                } description: {
                    Text(query.isEmpty ? "Your work in this notebook appears here." : "Try another command or result.")
                }.listRowBackground(Color.clear)
            } else {
                Section(model.sessions.currentSession?.name ?? "History") {
                    ForEach(results) { entry in
                        let id = entry.id
                        NavigationLink { CalculationRoute(id: id) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    if entry.isBookmarked { Image(systemName: "bookmark.fill").foregroundStyle(palette.tint) }
                                    Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                                        .foregroundStyle(palette.quiet)
                                }.font(.caption)
                                Text(String(entry.command.prefix(250))).font(.system(.subheadline, design: .monospaced))
                                    .foregroundStyle(palette.tint).lineLimit(2)
                                Text(String(entry.result.prefix(220))).font(.system(.title3, design: .rounded, weight: .medium))
                                    .lineLimit(2).monospacedDigit()
                            }.padding(.vertical, 6)
                        }
                        .contextMenu { EntryActions(entry: entry) }
                        .swipeActions(edge: .leading) {
                            Button { history.toggleBookmark(entry) } label: {
                                Label(entry.isBookmarked ? "Remove" : "Bookmark", systemImage: entry.isBookmarked ? "bookmark.slash" : "bookmark")
                            }.tint(palette.tint)
                        }
                        .swipeActions {
                            Button(role: .destructive) { deleting = id } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search calculations and results")
        .navigationTitle("History")
        .navigationDestination(item: $sharing) { rows in ShareStudio(rows: rows) }
        .confirmationDialog("Delete calculation?", isPresented: Binding(get: { deleting != nil }, set: { _ in deleting = nil }),
                            titleVisibility: .visible, presenting: deleting) { id in
            Button("Delete calculation", role: .destructive) {
                if let item = history.entries.first(where: { $0.id == id }) { history.deleteEntry(item) }
            }
        } message: { _ in
            if model.sessions.drive.connected { Text("This also removes it on your other connected devices.") }
        }
    }
}

/// A calculation can disappear during a background folder check. Keep a
/// stable ID in the navigation stack rather than a deleted SwiftData model.
struct CalculationRoute: View {
    @Environment(CalculatorViewModel.self) private var model
    let id: UUID

    var body: some View {
        if let entry = model.history.entries.first(where: { $0.id == id }) {
            ResultDetail(entry: entry)
        } else {
            ContentUnavailableView("Calculation removed", systemImage: "clock",
                                   description: Text("This calculation is no longer in your notebook."))
        }
    }
}

struct ResultDetail: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var copied = false
    @State private var showEditor = false
    @State private var naming = false
    @State private var savedName: String?
    @State private var showUpgrade = false
    @State private var exploring = false
    let entry: HistoryEntry

    var body: some View {
        let value = entry.value
        List {
            Section("Calculation") {
                Text(entry.command).font(.system(.body, design: .monospaced))
                    .textSelection(.enabled).foregroundStyle(palette.tint)
            }
            Section("Result") {
                switch value {
                case .plot(let graph):
                    ResultChart(graph: graph)
                        .frame(height: 244).padding(.vertical, 8)
                        .fullScreenCover(isPresented: $exploring) {
                            PlotInspector(graph: graph).environment(\.palette, palette)
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(graph.summary).font(.subheadline).foregroundStyle(palette.quiet)
                        if let fit = graph.fit {
                            Text(fit.equation).font(.system(.body, design: .rounded, weight: .medium))
                                .monospacedDigit().textSelection(.enabled)
                        }
                    }
                    Button { exploring = true } label: {
                        Label("Explore graph", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityIdentifier("ExplorePlot")
                    NavigationLink("Inspect data") {
                        List(graph.points) { dot in
                            Text(graph.caption(dot)).font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                        }.navigationTitle(graph.title)
                    }
                case .dataFrame(let frame):
                    TableResult(frame: frame)
                case .matrix(let matrix):
                    MatrixResult(rows: matrix)
                case .report(let data):
                    ReportResult(data: data)
                default:
                    Text(entry.copyText)
                        .font(.system(.title3, design: .rounded, weight: .medium))
                        .textSelection(.enabled).monospacedDigit()
                }
                Button {
                    UIPasteboard.general.string = entry.copyText
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy result", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .accessibilityIdentifier("CopyResult")
                NavigationLink { ShareStudio(rows: [SharedCalculation(entry)]) } label: {
                    Label("Format & share", systemImage: "square.and.arrow.up")
                }.accessibilityIdentifier("ShareCalculation")
            }
            Section {
                Button { model.use(entry.command) } label: { Label("Edit calculation", systemImage: "pencil") }
                    .accessibilityIdentifier("EditCalculation")
                if let value, value.canNameResult {
                    Button { naming = true } label: {
                        if let savedName {
                            Label("Saved as \(savedName)", systemImage: "checkmark.circle.fill")
                        } else {
                            Label("Save as variable", systemImage: "tray.and.arrow.down")
                        }
                    }
                    .accessibilityIdentifier("NameResult")
                    .sheet(isPresented: $naming) {
                        NameResultView(value: value) { savedName = $0 }
                    }
                }
                if value?.isNumericAnswer == true {
                    Button { model.use(entry.copyText) } label: { Label("Use result", systemImage: "arrow.down.left.square") }
                }
                if value?.scalar != nil, (try? Formula.parse(entry.command)) != nil {
                    Button {
                        if store.access.mayAddRecipe(currentCount: RecipeBook.shared.items.count) { showEditor = true }
                        else { showUpgrade = true }
                    } label: { Label("Save as recipe", systemImage: "function") }
                }
            }
        }
        .navigationTitle("Calculation")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.history.toggleBookmark(entry) } label: {
                    Label(entry.isBookmarked ? "Remove bookmark" : "Bookmark",
                          systemImage: entry.isBookmarked ? "bookmark.fill" : "bookmark")
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("BookmarkResult")
            }
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack { RecipeEditor(recipe: Recipe("", entry.command), book: RecipeBook.shared) }
        }
        .navigationDestination(isPresented: $showUpgrade) { UpgradeView() }
    }
}

private struct NameResultView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(CalculatorViewModel.self) private var model
    @AppStorage("decimalPlaces") private var places = 10
    @State private var name = ""
    @State private var shared = false
    @State private var failure: String?
    @FocusState private var focused: Bool
    let value: OperationResult
    let onSave: (String) -> Void

    private var key: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? { model.variableNameIssue(key) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let reference = Text(key.isEmpty ? "Value" : "$" + String(key.prefix(80)))
                        .font(.system(.callout, design: .monospaced, weight: .medium))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(palette.glow)
                    let answer = Text(value.summary(places: places))
                        .font(.system(.largeTitle, design: .rounded, weight: .medium))
                        .monospacedDigit().foregroundStyle(.white)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            reference.fixedSize()
                            Spacer(minLength: 14)
                            answer.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            reference
                            answer.lineLimit(2).minimumScaleFactor(0.55)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(18)
                    .listRowInsets(EdgeInsets()).listRowBackground(palette.screen)
                }
                Section {
                    TextField("Name, e.g. width", text: $name)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.done).onSubmit(save)
                        .accessibilityLabel("Variable name").accessibilityIdentifier("VariableName")
                        .accessibilityHint("Pick this name from Memory to use it in an expression.")
                    Toggle("Use in all notebooks", isOn: $shared)
                        .accessibilityIdentifier("ShareVariable")
                } footer: {
                    if !key.isEmpty, let problem {
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(.primary)
                    } else {
                        Text(shared ? "Shared on this device. Choose Terminal with shared values to include it in an export." :
                             "Saved at full precision in \(model.sessions.currentSession?.name ?? "this notebook"). Included when you export it.")
                            .foregroundStyle(palette.quiet)
                    }
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle") }
                }
            }
            .contentMargins(.top, 12)
            .navigationTitle("Save as variable")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("SaveVariable")
                }
            }
            .onAppear { focused = true }
        }
        .tint(palette.tint)
    }

    private func save() {
        guard problem == nil else { return }
        do {
            try model.saveVariable(value, named: key, shared: shared)
            onSave(key)
            dismiss()
            UIAccessibility.post(notification: .announcement, argument: "Saved as " + key)
        } catch {
            focused = false
            failure = error.localizedDescription
        }
    }
}

private struct TableResult: View {
    @Environment(\.palette) private var palette
    let frame: DataFrame
    @State private var count = 25
    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    ForEach(frame.columns.indices, id: \.self) { column in Text(frame.columns[column]).bold() }
                }
                Divider()
                ForEach(frame.data.indices.prefix(count), id: \.self) { row in
                    GridRow {
                        ForEach(frame.columns.indices, id: \.self) { column in
                            Text(frame.data[row][column] ?? "—").monospacedDigit()
                        }
                    }
                }
            }.font(.callout).textSelection(.enabled)
        }
        if count < frame.data.count { Button("Show more rows") { count += 25 } }
        Text("\(frame.data.count) rows × \(frame.columns.count) columns").font(.footnote).foregroundStyle(palette.quiet)
    }
}

private struct MatrixResult: View {
    @Environment(\.palette) private var palette
    let rows: [[Double]]
    @State private var count = 16
    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 10) {
                ForEach(rows.indices.prefix(count), id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { col in
                            Text(OperationResult.format(rows[row][col]))
                        }
                    }
                }
            }.font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        }
        if count < rows.count { Button("Show more rows") { count += 16 } }
        Text("\(rows.count) rows × \(rows.first?.count ?? 0) columns").font(.footnote).foregroundStyle(palette.quiet)
    }
}

private struct ReportResult: View {
    let data: Data
    var body: some View {
        if let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            ForEach(values.keys.sorted(), id: \.self) { key in
                if let value = values[key] {
                    LabeledContent {
                        Text(format(value)).monospacedDigit().textSelection(.enabled)
                    } label: { Text(key.replacingOccurrences(of: "_", with: " ").capitalized) }
                }
            }
        } else {
            Text(String(decoding: data, as: UTF8.self)).font(.body.monospaced()).textSelection(.enabled)
        }
    }

    private func format(_ field: Any) -> String {
        if let details = field as? [String: Any] {
            return details.keys.sorted().compactMap { key in details[key].map { "\(key)   \(format($0))" } }.joined(separator: "\n")
        }
        if let items = field as? [Any] { return items.isEmpty ? "None" : items.map { format($0) }.joined(separator: ", ") }
        if let n = field as? NSNumber { return OperationResult.format(n.doubleValue) }
        if field is NSNull { return "—" }
        return String(describing: field)
    }
}
