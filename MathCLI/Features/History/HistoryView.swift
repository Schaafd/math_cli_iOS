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
    @State private var fileName = "Math CLI"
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
                        Button("Notebook archive · JSON") { export([session]) }
                        Button("Readable notes · Markdown") { export([session], markdown: true) }
                    } label: { Label("Export current notebook", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("ExportNotebook")
                }
                Button { export(sessions.sessions) } label: { Label("Back up all notebooks", systemImage: "archivebox") }
            } header: { Text("Files") } footer: {
                Text("Imports create new notebooks without running saved commands. Archives include history, bookmarks, drafts, local variables and functions.")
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
        } message: { _ in Text("Its history, bookmarks, local variables and functions will be deleted permanently.") }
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
                        .font(.title3).foregroundStyle(active ? palette.tint : Color.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.name).font(.headline).lineLimit(2)
                        Text("\(session.entries.count) saved · \(session.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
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
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Options for " + session.name)
        }.padding(.vertical, 4)
    }

    private func export(_ items: [Session], markdown: Bool = false) {
        do {
            let name = items.count == 1 ? items[0].name : "Math CLI notebooks"
            let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            fileName = String(clean.prefix(80)) + (markdown ? ".md" : ".json")
            format = markdown ? .plainText : .json
            document = markdown ? makeMathCLIMarkdownDocument(from: items) : try makeMathCLIJSONDocument(from: items)
            exporting = true
        } catch { issue = error.localizedDescription }
    }
}

struct HistoryView: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var query = ""
    @State private var bookmarksOnly = false
    @State private var deleting: HistoryEntry?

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
            if results.isEmpty {
                ContentUnavailableView {
                    Label(bookmarksOnly ? "No bookmarks" : "No calculations", systemImage: bookmarksOnly ? "bookmark" : "clock")
                } description: {
                    Text(query.isEmpty ? "Your work in this notebook appears here." : "Try another command or result.")
                }.listRowBackground(Color.clear)
            } else {
                Section(model.sessions.currentSession?.name ?? "History") {
                    ForEach(results) { entry in
                        NavigationLink { ResultDetail(entry: entry) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    if entry.isBookmarked { Image(systemName: "bookmark.fill").foregroundStyle(palette.tint) }
                                    Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                                        .foregroundStyle(.secondary)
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
                            Button(role: .destructive) { deleting = entry } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search calculations and results")
        .navigationTitle("History")
        .confirmationDialog("Delete calculation?", isPresented: Binding(get: { deleting != nil }, set: { _ in deleting = nil }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete calculation", role: .destructive) { history.deleteEntry(item) }
        }
    }
}

struct ResultDetail: View {
    @Environment(CalculatorViewModel.self) private var model
    @Environment(ProStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var copied = false
    @State private var showEditor = false
    @State private var showUpgrade = false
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
                    ResultChart(graph: graph).frame(height: 244).padding(.vertical, 8)
                    Text(graph.summary).font(.subheadline).foregroundStyle(.secondary)
                    NavigationLink("Inspect data") {
                        List(graph.points) { dot in
                            Text(ResultChart(graph: graph).caption(dot)).font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                        }.navigationTitle(graph.title)
                    }
                case .dataFrame(let frame):
                    TableResult(frame: frame)
                case .matrix(let matrix):
                    ScrollView(.horizontal) {
                        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 10) {
                            ForEach(matrix.indices, id: \.self) { row in
                                GridRow {
                                    ForEach(matrix[row].indices, id: \.self) { col in
                                        Text(OperationResult.format(matrix[row][col]))
                                    }
                                }
                            }
                        }.font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }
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
                ShareLink(item: "\(entry.command)\n\(entry.copyText)")
            }
            Section {
                Button { model.use(entry.command) } label: { Label("Edit calculation", systemImage: "pencil") }
                    .accessibilityIdentifier("EditCalculation")
                if value?.scalar != nil {
                    Button { model.use(entry.copyText) } label: { Label("Use result", systemImage: "arrow.down.left.square") }
                }
                Button { model.history.toggleBookmark(entry) } label: {
                    Label(entry.isBookmarked ? "Remove bookmark" : "Bookmark",
                          systemImage: entry.isBookmarked ? "bookmark.fill" : "bookmark")
                }
                .accessibilityIdentifier("BookmarkResult")
                if (try? Formula.parse(entry.command)) != nil {
                    Button {
                        if store.access.mayAddRecipe(currentCount: RecipeBook.shared.items.count) { showEditor = true }
                        else { showUpgrade = true }
                    } label: { Label("Save as recipe", systemImage: "function") }
                }
            }
        }
        .navigationTitle("Calculation")
        .sheet(isPresented: $showEditor) {
            NavigationStack { RecipeEditor(recipe: Recipe("", entry.command), book: RecipeBook.shared) }
        }
        .navigationDestination(isPresented: $showUpgrade) { UpgradeView() }
    }
}

private struct TableResult: View {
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
        Text("\(frame.data.count) rows × \(frame.columns.count) columns").font(.footnote).foregroundStyle(.secondary)
    }
}
