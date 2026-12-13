import Foundation
import Observation
import SwiftData

/// Portable folder sync. SwiftData stays local, so the calculator can still
/// save immediately on an airplane, without a provider, or after disconnect.
@MainActor
@Observable
final class NotebookDrive {
    private let defaults: UserDefaults
    private let bookmarkKey = "MathCLI.DriveBookmark"
    private let nameKey = "MathCLI.DriveFolder"
    private let checkedKey = "MathCLI.DriveChecked"
    private(set) var folderName: String?
    private(set) var lastCheck: Date?
    private(set) var busy = false
    private(set) var issue: String?
    private(set) var connected = false
    var available = true
    let writer: String
    let account: SyncIdentity
    private var connection = UUID()
    @ObservationIgnored weak var manager: SessionManager?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var changedDuringSync = false
    @ObservationIgnored private var applying = false

    init(defaults: UserDefaults, credentials: (any SyncCredentials)? = nil) {
        self.defaults = defaults
        account = SyncIdentity(credentials: credentials, defaults: defaults)
        let key = "MathCLI.DriveWriter"
        if let existing = defaults.string(forKey: key), UUID(syncID: existing) != nil {
            writer = existing
        } else {
            writer = UUID().syncID
            defaults.set(writer, forKey: key)
        }
        folderName = defaults.string(forKey: nameKey)
        lastCheck = defaults.object(forKey: checkedKey) as? Date
        connected = defaults.data(forKey: bookmarkKey) != nil
    }

    func connect(_ url: URL) async {
        guard !busy, available, account.signedIn else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            guard access else { throw NotebookReplica.Problem.permission }
            // iOS security scope comes from the Files folder picker. Save the
            // bookmark only after the user explicitly chooses the directory.
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(bookmark, forKey: bookmarkKey)
            folderName = url.lastPathComponent
            defaults.set(folderName, forKey: nameKey)
            connected = true
            await check()
        } catch { issue = error.localizedDescription }
    }

    func disconnect() {
        guard !busy else { return }
        forgetFolder()
    }

    func authorize(_ user: String) async throws {
        // The app may have resumed a folder check while Apple's sheet was
        // onscreen. Invalidate that check even when drive.busy is true.
        forgetFolder()
        try await account.authorize(user)
    }

    func signOut() {
        account.signOut()
        forgetFolder()
    }

    private func forgetFolder() {
        connection = UUID()
        pending?.cancel()
        pending = nil
        changedDuringSync = false
        for key in [bookmarkKey, nameKey, checkedKey] { defaults.removeObject(forKey: key) }
        folderName = nil
        lastCheck = nil
        issue = nil
        connected = false
    }

    func schedule() {
        guard connected, available, !applying, account.signedIn else { return }
        if busy { changedDuringSync = true; return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            await self?.check()
        }
    }

    func watch() async {
        while connected, available, !Task.isCancelled {
            await check()
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    func check() async {
        guard available, !busy, let bookmark = defaults.data(forKey: bookmarkKey) else { return }
        let generation = connection
        busy = true
        defer {
            busy = false
            if changedDuringSync {
                changedDuringSync = false
                schedule()
            }
        }
        do {
            let verified = await account.refresh()
            guard generation == connection, !Task.isCancelled else { return }
            guard verified && account.signedIn else {
                if !account.signedIn {
                    issue = account.issue ?? SyncIdentity.Problem.signInRequired.localizedDescription
                }
                return
            }
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
            guard url.startAccessingSecurityScopedResource() else { throw NotebookReplica.Problem.permission }
            defer { url.stopAccessingSecurityScopedResource() }
            if stale {
                let fresh = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                defaults.set(fresh, forKey: bookmarkKey)
            }
            try await transfer(in: url, generation: generation)
            guard connection == generation else { return }
            issue = nil
            lastCheck = Date()
            defaults.set(lastCheck, forKey: checkedKey)
        } catch {
            if connection == generation { issue = error.localizedDescription }
        }
    }

    func synchronize(in folder: URL) async throws {
        let generation = connection
        guard await account.refresh() else { throw SyncIdentity.Problem.signInRequired }
        try await transfer(in: folder, generation: generation)
    }

    private func transfer(in folder: URL, generation: UUID) async throws {
        guard account.signedIn, generation == connection, !Task.isCancelled else {
            throw SyncIdentity.Problem.signInRequired
        }
        let files = DriveFiles(folder: folder)
        let copies = try await Task.detached(priority: .utility) { try files.read() }.value
        guard account.signedIn, generation == connection, !Task.isCancelled else {
            throw SyncIdentity.Problem.signInRequired
        }
        guard let manager else { return }
        // Reconcile against the latest saved models *after* provider I/O.
        // No awaits between capturing the local state and committing it.
        let updates = try reconcile(copies, with: manager)
        if !updates.isEmpty {
            try await Task.detached(priority: .utility) { try files.write(updates) }.value
        }
    }

    private struct Change {
        let session: Session
        let added: Bool
        let state: NotebookReplica.State
        let document: TerminalDocument?
        let ids: [String]
    }

    private func reconcile(_ files: DriveFiles.Copies, with manager: SessionManager) throws -> [NotebookReplica] {
        typealias Replica = NotebookReplica
        let context = manager.modelContext
        if context.hasChanges { try context.save() }
        let stored = try context.fetch(FetchDescriptor<Session>(sortBy: [SortDescriptor(\.createdAt)]))
        var local: [String: Session] = [:]
        var owners: [String: String] = [:]
        for item in stored {
            local[item.id.syncID] = item
            for entry in item.entries { owners[entry.id.syncID] = item.id.syncID }
        }
        let keys = stored.map { $0.id.syncID } + files.keys.filter { local[$0] == nil }.sorted()
        guard keys.count <= 500 else { throw Replica.Problem.tooLarge }
        var updates: [Replica] = [], changes: [Change] = []
        // Keep an incoming rename from stealing the title of a local notebook
        // which sorts later by creation date.
        var names = Set(stored.filter { $0.syncDeleted != true }.map { $0.name.lowercased() })
        for key in keys {
            guard let uuid = UUID(syncID: key) else { throw Replica.Problem.invalid }
            let session = local[key]
            if let session, session.syncDeleted != true { names.remove(session.name.lowercased()) }
            let state = try session?.syncData.map { try JSONDecoder().decode(Replica.State.self, from: $0) }
            var packet = state?.packet ?? Replica(book: uuid, writer: writer)
            guard packet.book == key else { throw Replica.Problem.invalid }
            packet.writer = writer
            var localFields: [(String, String)] = []
            if let session, session.syncDeleted != true {
                try verifyStorage(session)
                let document = NotebookTransfer.terminal(session)
                let ids = session.orderedEntries.map { $0.id.syncID }
                localFields = try packet.projection(document, ids: ids)
                try packet.edit(localFields, since: state?.seen ?? [:])
            }
            let before = packet
            let sources = files[key] ?? [:]
            for replica in sources.values { try packet.merge(replica) }
            if packet.isDeleted && session == nil { continue }
            if sources[writer] != packet {
                _ = try packet.encoded()
                updates.append(packet)
            }
            if packet.isDeleted {
                if let session, session.syncDeleted != true || packet != state?.packet {
                    changes.append(Change(session: session, added: false,
                                          state: .init(packet: packet, projection: []), document: nil, ids: []))
                }
                continue
            }
            if let session, session.syncDeleted != true, before == packet {
                names.insert(session.name.lowercased())
                if state?.packet != packet {
                    changes.append(Change(session: session, added: false,
                                          state: .init(packet: packet, projection: localFields), document: nil, ids: []))
                }
                continue
            }
            let ids = packet.rowIDs
            for id in ids {
                if let owner = owners[id], owner != key { throw Replica.Problem.collision }
                owners[id] = key
            }
            var document = try packet.document(ids: ids)
            document.name = SessionManager.unique(document.name, among: names)
            names.insert(document.name.lowercased())
            let target = session ?? Session(name: document.name, isActive: true)
            if session == nil { target.id = uuid }
            let fields = try packet.projection(document, ids: ids)
            let incoming = Replica.State(packet: packet, projection: fields)
            changes.append(Change(session: target, added: session == nil || session?.syncDeleted == true,
                                  state: incoming, document: document, ids: ids))
        }
        if !changes.isEmpty { try commit(changes, to: manager) }
        return updates
    }

    /// Never interpret unreadable local values as a deletion on every device.
    private func verifyStorage(_ session: Session) throws {
        if session.entries.contains(where: { $0.payload != nil && $0.value == nil }) {
            throw NotebookReplica.Problem.invalid
        }
        for bytes in [session.namedValuesData, session.answerData].compactMap({ $0 }) {
            _ = try JSONDecoder().decode([String: OperationResult].self, from: bytes)
        }
        if let data = session.definitionsData {
            _ = try JSONDecoder().decode([String: UserFunction].self, from: data)
        }
    }

    private func commit(_ changes: [Change], to manager: SessionManager) throws {
        let context = manager.modelContext
        var added: [Session] = []
        var removed = Set<UUID>()
        applying = true
        defer { applying = false }
        do {
            for change in changes {
                let session = change.session
                if change.state.packet.isDeleted {
                    try manager.markRemoved(session, replica: change.state.packet)
                    removed.insert(session.id)
                    continue
                }
                session.syncData = try JSONEncoder().encode(change.state)
                guard let document = change.document else { continue }
                if change.added {
                    if session.modelContext == nil { context.insert(session) }
                    session.syncDeleted = nil
                    session.isActive = true
                    added.append(session)
                }
                session.name = document.name
                try session.prepareMemory(values: document.values, definitions: document.definitions)
                let existing = session.orderedEntries
                var lookup: [String: HistoryEntry] = [:]
                let hidden = Set(existing.prefix { !session.shows($0) }.map { $0.id.syncID })
                for row in existing { lookup[row.id.syncID] = row }
                for (index, pair) in zip(change.ids, document.history ?? []).enumerated() {
                    let (key, line) = pair
                    let row: HistoryEntry
                    if let saved = lookup.removeValue(forKey: key) {
                        row = saved
                    } else {
                        guard let id = UUID(syncID: key) else { throw NotebookReplica.Problem.invalid }
                        let text: String
                        if case .string(let string) = line.value { text = string } else { text = line.value.description }
                        row = HistoryEntry(command: line.command, result: text, timestamp: line.timestamp,
                                           session: session, payload: try JSONEncoder().encode(line.value.checked()))
                        row.id = id
                        context.insert(row)
                    }
                    row.isBookmarked = line.bookmarked
                    row.bookmarkName = line.bookmarkName
                    row.sequenceNumber = index + 1
                }
                if session.clearedSequence != nil || session.clearedThrough != nil {
                    session.clearedSequence = change.ids.prefix(while: hidden.contains).count
                }
                for orphan in lookup.values { context.delete(orphan) }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        manager.didMerge(added, removed: removed)
    }
}
