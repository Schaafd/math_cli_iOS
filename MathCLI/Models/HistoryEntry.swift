import Foundation
import SwiftData

@Model
final class HistoryEntry {
    @Attribute(.unique) var id: UUID
    var command: String
    var result: String
    var timestamp: Date
    // SwiftData inverse collections are unordered. Imported wall times can
    // tie or go backwards, so keep the calculation order independently.
    var sequenceNumber: Int?
    var isBookmarked: Bool
    var bookmarkName: String?
    var session: Session?

    // Optional for lightweight migration of existing, display-only history.
    @Attribute(.externalStorage) var payload: Data?
    @Transient private var decoded = DecodedResult()

    init(command: String, result: String, timestamp: Date = Date(), isBookmarked: Bool = false,
         bookmarkName: String? = nil, session: Session? = nil, payload: Data? = nil) {
        self.id = UUID()
        self.command = command
        self.result = result
        self.timestamp = timestamp
        self.isBookmarked = isBookmarked
        self.bookmarkName = bookmarkName
        self.session = session
        self.payload = payload
    }

    @MainActor var value: OperationResult? {
        guard let payload else { return nil }
        return decoded.result(for: payload)
    }

    @MainActor var copyText: String { value?.copyText ?? result }
}

/// Rows are immutable except for bookmarks. Decode a graph or table once
/// when its row first appears, never for every keystroke on the same screen.
private final class DecodedResult {
    private var source: Data?
    private var value: OperationResult?
    nonisolated init() {}
    @MainActor func result(for data: Data) -> OperationResult? {
        if data != source {
            source = data
            value = try? JSONDecoder().decode(OperationResult.self, from: data)
        }
        return value
    }
}

@MainActor
@Observable
final class HistoryManager {
    private(set) var entries: [HistoryEntry] = []
    private(set) var currentSession: Session?
    private let modelContext: ModelContext
    var saveError: String?
    @ObservationIgnored var didSave: (() -> Void)?
    var maxEntries: Int

    init(modelContext: ModelContext, session: Session? = nil, maxEntries: Int = 1000) {
        self.modelContext = modelContext
        self.maxEntries = maxEntries
        setCurrentSession(session)
    }

    func setCurrentSession(_ session: Session?) {
        currentSession = session
        entries = session.map { Array($0.orderedEntries.reversed()) } ?? []
    }

    func addEntry(command: String, result: String, value: OperationResult? = nil) {
        let data = value.flatMap { try? JSONEncoder().encode($0) }
        let entry = HistoryEntry(command: command, result: result, session: currentSession, payload: data)
        // If the user removed entries after clearing the display, the next
        // calculation still has to land beyond that clear marker.
        entry.sequenceNumber = max(entries.first?.sequenceNumber ?? 0, currentSession?.clearedSequence ?? 0) + 1
        // Assigning session sets the inverse relationship. Appending to both
        // sides as well would create duplicate rows during the same launch.
        modelContext.insert(entry)
        entries.insert(entry, at: 0)
        // A device's retention preference must never erase a longer remote tape.
        if currentSession?.syncData == nil && maxEntries > 0 && entries.count > maxEntries {
            var normal = 0
            entries.removeAll { candidate in
                guard !candidate.isBookmarked else { return false }
                normal += 1
                if normal <= maxEntries { return false }
                modelContext.delete(candidate)
                return true
            }
        }
        saveHistory()
    }

    func bookmark(entry: HistoryEntry, name: String) {
        entry.isBookmarked = true
        entry.bookmarkName = name
        saveHistory()
    }

    func removeBookmark(entry: HistoryEntry) {
        entry.isBookmarked = false
        entry.bookmarkName = nil
        saveHistory()
    }

    func toggleBookmark(_ entry: HistoryEntry) {
        if entry.isBookmarked { removeBookmark(entry: entry) }
        else { bookmark(entry: entry, name: entry.command) }
    }

    func deleteEntry(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        modelContext.delete(entry)
        saveHistory()
    }

    func clearHistory() {
        for entry in entries where !entry.isBookmarked { modelContext.delete(entry) }
        entries.removeAll { !$0.isBookmarked }
        saveHistory()
    }

    func getBookmarks() -> [HistoryEntry] { entries.filter(\.isBookmarked) }

    func searchHistory(query: String) -> [HistoryEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return entries }
        return entries.filter {
            $0.command.localizedCaseInsensitiveContains(term) ||
            $0.result.localizedCaseInsensitiveContains(term) ||
            ($0.bookmarkName?.localizedCaseInsensitiveContains(term) == true)
        }
    }

    @discardableResult
    func saveHistory() -> Bool {
        do {
            if modelContext.hasChanges {
                try modelContext.save()
                didSave?()
            }
            saveError = nil
            return true
        } catch {
            saveError = "Changes couldn’t be saved. Check device storage and export your calculations before closing Math CLI."
            return false
        }
    }
}
