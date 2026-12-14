import Foundation
import SwiftData

@Model
final class Session {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var isActive: Bool
    var draft: String?
    // Local working state, like the calculator draft. Never part of a
    // terminal command, replicated notebook or StoreKit entitlement.
    var calculatorMemory: Double?
    var graphDraft: Data?
    var clearedThrough: Date?
    var clearedSequence: Int?
    @Attribute(.externalStorage) var syncData: Data?
    // A removed notebook keeps only deletion clocks, never its title or contents.
    var syncDeleted: Bool?

    // Optional fields allow the original persistent schema to migrate
    // without changing a notebook's identity, history or legacy defaults.
    @Attribute(.externalStorage) var namedValuesData: Data?
    @Attribute(.externalStorage) var answerData: Data?
    @Attribute(.externalStorage) var definitionsData: Data?
    @Attribute(.externalStorage) var recoveryData: Data?
    @Relationship(deleteRule: .cascade, inverse: \HistoryEntry.session)
    var entries: [HistoryEntry] = []

    init(name: String, createdAt: Date = Date(), isActive: Bool = false) {
        id = UUID()
        self.name = name
        self.createdAt = createdAt
        self.isActive = isActive
    }
}

extension Session: NotebookMemory {
    func makeWriteCheck() -> () -> Bool {
        // Migration also uses fresh, not-yet-inserted notebooks. For managed
        // rows, SwiftUI may retain a reference beyond the context's lifetime.
        // Check the context before reading any persisted property, even id.
        guard let owner = modelContext else { return { [weak self] in self != nil } }
        return { [weak owner, weak self] in
            guard let owner, let self, self.modelContext === owner, !self.isDeleted else { return false }
            return self.syncDeleted != true
        }
    }

    /// Old rows without a sequence retain their original date ordering and
    /// sort before newly added calculations. Do not rewrite an old store.
    var orderedEntries: [HistoryEntry] {
        entries.sorted {
            let a = $0.sequenceNumber ?? 0, b = $1.sequenceNumber ?? 0
            if a != b { return a < b }
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func shows(_ entry: HistoryEntry) -> Bool {
        if let clearedSequence { return (entry.sequenceNumber ?? 0) > clearedSequence }
        guard entry.sequenceNumber == nil, let clearedThrough else { return true }
        return entry.timestamp > clearedThrough
    }
}

@MainActor
@Observable
final class SessionManager {
    private(set) var currentSession: Session?
    private(set) var sessions: [Session] = []
    let history: HistoryManager
    let modelContext: ModelContext
    let drive: NotebookDrive
    private let defaults: UserDefaults
    private let selectedKey = "MathCLI.ActiveNotebook"
    var activeSession: Session? { currentSession }

    init(modelContext: ModelContext, defaults: UserDefaults? = nil, credentials: (any SyncCredentials)? = nil) {
        self.modelContext = modelContext
        self.defaults = defaults ?? WorkspaceDefaults.current
        self.history = HistoryManager(modelContext: modelContext)
        self.drive = NotebookDrive(defaults: defaults ?? WorkspaceDefaults.current, credentials: credentials)
        drive.manager = self
        history.didSave = { [weak self] in self?.drive.schedule() }
        do {
            sessions = try modelContext.fetch(FetchDescriptor<Session>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).filter { $0.syncDeleted != true }
            let selected = self.defaults.string(forKey: selectedKey)
            if let saved = sessions.first(where: { $0.isActive && $0.id.uuidString == selected }) ??
                sessions.first(where: \.isActive) ?? sessions.first {
                switchToSession(saved)
            } else {
                createSession(name: "Scratchpad")
            }
        } catch {
            history.saveError = "Notebooks couldn’t be read. Please reopen Math Zen. Your saved data hasn’t been replaced."
        }
    }

    var draft: String {
        get { currentSession?.draft ?? "" }
        set {
            if newValue != draft { currentSession?.draft = newValue.isEmpty ? nil : newValue }
        }
    }

    static func unique(_ requested: String, among names: Set<String>) -> String {
        let base = String(requested.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        var title = base
        var suffix = 2
        while names.contains(title.lowercased()) {
            let number = " (\(suffix))"
            title = String(base.prefix(80 - number.count)) + number
            suffix += 1
        }
        return title
    }

    @discardableResult
    func createSession(name: String? = nil) -> Session {
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var n = sessions.count + 1
        let names = Set(sessions.map { $0.name.lowercased() })
        while names.contains("notebook \(n)") { n += 1 }
        let proposed = title.isEmpty ? "Notebook \(n)" : title
        let session = Session(name: Self.unique(proposed, among: names), isActive: true)
        modelContext.insert(session)
        sessions.insert(session, at: 0)
        switchToSession(session)
        return session
    }

    func switchToSession(_ session: Session) {
        if !session.isActive { session.isActive = true }
        currentSession = session
        VariableStore.shared.setSession(session.id, memory: session)
        FunctionRegistry.shared.setSession(session.id, memory: session)
        history.setCurrentSession(session)
        if history.saveHistory() {
            defaults.set(session.id.uuidString, forKey: selectedKey)
            showMemoryWarnings()
        }
    }

    func showMemoryWarnings() {
        let warnings = [VariableStore.shared.takeWarning(), FunctionRegistry.shared.takeWarning()].compactMap { $0 }
        guard !warnings.isEmpty else { return }
        history.saveError = ([history.saveError].compactMap { $0 } + warnings).joined(separator: "\n")
    }

    func closeSession(_ session: Session) {
        session.isActive = false
        selectReplacement(for: session.id)
    }

    func deleteSession(_ session: Session) {
        let id = session.id
        if let data = session.syncData {
            do {
                var state = try JSONDecoder().decode(NotebookReplica.State.self, from: data).packet
                state.writer = drive.writer
                try state.edit([], since: [:])
                try markRemoved(session, replica: state)
            } catch {
                history.saveError = "Couldn’t record the deletion. Your notebook was kept."
                return
            }
        } else {
            modelContext.delete(session)
        }
        sessions.removeAll { $0.id == id }
        selectReplacement(for: id)
        guard history.saveError == nil else { return }
        VariableStore.shared.removeSession(id)
        FunctionRegistry.shared.removeSession(id)
        TableLibrary.shared.removeSession(id)
    }

    func markRemoved(_ session: Session, replica: NotebookReplica) throws {
        session.syncData = try JSONEncoder().encode(NotebookReplica.State(packet: replica, projection: []))
        session.syncDeleted = true
        session.isActive = false
        session.name = ""
        session.draft = nil
        session.calculatorMemory = nil
        session.graphDraft = nil
        session.namedValuesData = nil
        session.answerData = nil
        session.definitionsData = nil
        session.recoveryData = nil
        session.clearedSequence = nil
        session.clearedThrough = nil
        for row in session.entries { modelContext.delete(row) }
    }

    func didMerge(_ incoming: [Session], removed: Set<UUID>) {
        sessions.removeAll { removed.contains($0.id) }
        sessions.insert(contentsOf: incoming, at: 0)
        for id in removed {
            VariableStore.shared.removeSession(id)
            FunctionRegistry.shared.removeSession(id)
            TableLibrary.shared.removeSession(id)
        }
        if let current = currentSession, !removed.contains(current.id) {
            VariableStore.shared.setSession(current.id, memory: current, reloading: true)
            FunctionRegistry.shared.setSession(current.id, memory: current, reloading: true)
            history.setCurrentSession(current)
        } else if let next = sessions.first(where: \.isActive) ?? sessions.first {
            switchToSession(next)
        } else {
            createSession(name: "Scratchpad")
        }
    }

    private func selectReplacement(for id: UUID) {
        if currentSession?.id == id {
            if let next = sessions.first(where: { $0.isActive && $0.id != id }) {
                switchToSession(next)
            } else {
                createSession(name: sessions.isEmpty ? "Scratchpad" : nil)
            }
        } else {
            history.saveHistory()
        }
    }

    func renameSession(_ session: Session, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let names = Set(sessions.filter { $0.id != session.id }.map { $0.name.lowercased() })
        session.name = Self.unique(trimmed, among: names)
        history.saveHistory()
    }

    func didImport(_ notebooks: [Session]) {
        guard let first = notebooks.first else { return }
        sessions.insert(contentsOf: notebooks, at: 0)
        switchToSession(first)
    }
}
