//
//  NotebookTransfer.swift
//  MathCLI
//
//  Native archives, terminal sessions and notebook restoration
//

import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

struct MathCLITextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .plainText, .commaSeparatedText] }

    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            text = ""
            return
        }
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = Data(text.utf8)
        return FileWrapper(regularFileWithContents: data)
    }
}

struct MathCLISessionArchive: Codable {
    let version: Int
    let exportedAt: Date
    let sessions: [MathCLISessionSnapshot]
    var selectedSessionID: UUID?
    // Older full-app backups stored these outside the sessions array.
    var variables: [String: String]?
    var functions: [UserFunction]?

    @MainActor
    init(sessions: [Session], selected: UUID? = nil) {
        self.selectedSessionID = selected.flatMap { id in sessions.contains { $0.id == id } ? id : nil }
        self.version = 1
        self.exportedAt = Date()
        self.sessions = sessions
            .sorted { $0.createdAt < $1.createdAt }
            .map { MathCLISessionSnapshot(session: $0) }
    }
}

struct MathCLISessionSnapshot: Codable {
    let id: UUID
    let name: String
    let createdAt: Date
    let isActive: Bool
    let commands: [MathCLIHistoryEntrySnapshot]
    var values: [String: OperationResult]?
    var definitions: [String: UserFunction]?
    var draft: String?
    // Optional so native backups predating the instruments remain readable.
    // The terminal and Drive documents intentionally have no such fields.
    var graphDraft: Data?
    var calculatorMemory: Double?
    var clearedThroughSeconds: Double?
    var clearedCount: Int?

    @MainActor
    init(session: Session) {
        self.values = VariableStore.shared.values(for: session.id, memory: session)
        self.definitions = FunctionRegistry.shared.functions(for: session.id, memory: session)
        self.draft = session.draft
        self.graphDraft = session.graphDraft
        self.calculatorMemory = session.calculatorMemory
        self.clearedThroughSeconds = session.clearedThrough?.timeIntervalSince1970
        self.id = session.id
        self.name = session.name
        self.createdAt = session.createdAt
        self.isActive = session.isActive
        let ordered = session.orderedEntries
        if session.clearedSequence != nil || session.clearedThrough != nil {
            self.clearedCount = ordered.prefix { !session.shows($0) }.count
        }
        self.commands = ordered.map { MathCLIHistoryEntrySnapshot(entry: $0) }
    }
}

struct MathCLIHistoryEntrySnapshot: Codable {
    let id: UUID
    let command: String
    let result: String
    let timestamp: Date
    let isBookmarked: Bool
    let bookmarkName: String?
    var value: OperationResult?
    var timestampSeconds: Double?

    @MainActor
    init(entry: HistoryEntry) {
        self.value = entry.value
        self.timestampSeconds = entry.timestamp.timeIntervalSince1970
        self.id = entry.id
        self.command = entry.command
        self.result = entry.result
        self.timestamp = entry.timestamp
        self.isBookmarked = entry.isBookmarked
        self.bookmarkName = entry.bookmarkName
    }
}

@MainActor
func makeMathCLIJSONDocument(from sessions: [Session], selected: UUID? = nil) throws -> MathCLITextDocument {
    // An archive offered as a backup must fit the same bounds as its reader.
    guard (1...500).contains(sessions.count) else {
        throw OperationError.invalidValue("Export between 1 and 500 notebooks at a time.")
    }
    let archive = MathCLISessionArchive(sessions: sessions, selected: selected)
    for item in archive.sessions {
        if let data = item.graphDraft, GraphDraft.decode(data) == nil {
            throw OperationError.invalidValue("A saved graph is unreadable. Check the graph before backing up.")
        }
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              item.name.count <= 512, (item.draft?.utf8.count ?? 0) <= 65_536,
              item.commands.count <= 100_000, item.commands.allSatisfy({ $0.command.utf8.count <= 65_536 }),
              (item.values?.count ?? 0) <= 4096, (item.definitions?.count ?? 0) <= 1024 else {
            throw OperationError.invalidValue("This notebook exceeds the backup limits. Export readable notes instead.")
        }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(archive)
    guard data.count <= NotebookTransfer.byteLimit else {
        throw OperationError.invalidValue("This archive exceeds 32 MB. Export notebooks individually or save readable notes.")
    }
    return MathCLITextDocument(text: String(decoding: data, as: UTF8.self))
}

@MainActor
func makeMathCLIMarkdownDocument(from sessions: [Session]) -> MathCLITextDocument {
    let dateFormatter = ISO8601DateFormatter()
    var markdown = "# Math Zen Sessions\n\n"
    markdown += "Exported: \(dateFormatter.string(from: Date()))\n\n"

    for session in sessions.sorted(by: { $0.createdAt < $1.createdAt }) {
        markdown += "## \(session.name)\n\n"
        markdown += "- ID: `\(session.id.uuidString)`\n"
        markdown += "- Created: \(dateFormatter.string(from: session.createdAt))\n"
        markdown += "- Active: \(session.isActive ? "yes" : "no")\n\n"

        let entries = session.orderedEntries
        if entries.isEmpty {
            markdown += "_No commands recorded._\n\n"
            continue
        }

        for entry in entries {
            markdown += "### \(dateFormatter.string(from: entry.timestamp))\n\n"
            if entry.isBookmarked {
                markdown += "- Bookmark: \(entry.bookmarkName ?? "yes")\n"
            }
            markdown += "```text\n\(entry.command)\n```\n\n"
            markdown += "Result:\n\n```text\n\(entry.result)\n```\n\n"
        }
    }

    return MathCLITextDocument(text: markdown)
}

struct NotebookCopy {
    let session: Session
    let values: [String: OperationResult]
    let definitions: [String: UserFunction]
    let entries: [HistoryEntry]
}

enum NotebookTransfer {
    static let byteLimit = TerminalDocument.limit

    static func terminal(_ session: Session, includeShared: Bool = false) -> TerminalDocument {
        var values = VariableStore.shared.values(for: session.id, memory: session)
        var functions = FunctionRegistry.shared.functions(for: session.id, memory: session)
        if includeShared {
            values.merge(VariableStore.shared.sharedValues) { local, _ in local }
            functions.merge(FunctionRegistry.shared.sharedDefinitions) { local, _ in local }
        }
        let lines = session.orderedEntries.map { entry in
            TerminalDocument.Line(command: entry.command, value: entry.value ?? .legacy(entry.result),
                                  timestamp: entry.timestamp, bookmarked: entry.isBookmarked,
                                  bookmarkName: entry.bookmarkName)
        }
        return TerminalDocument(name: session.name, values: values, definitions: functions, history: lines)
    }

    static func fromTerminal(_ input: TerminalDocument) throws -> NotebookCopy {
        let session = Session(name: input.name, isActive: true)
        let entries = try (input.history ?? []).map { item in
            let text: String
            if case .string(let string) = item.value { text = string } else { text = item.value.description }
            return HistoryEntry(command: item.command, result: text, timestamp: item.timestamp,
                                isBookmarked: item.bookmarked, bookmarkName: item.bookmarkName,
                                payload: try JSONEncoder().encode(item.value.checked()))
        }
        return NotebookCopy(session: session, values: input.values, definitions: input.definitions, entries: entries)
    }

    /// Validate all rows and definitions before inserting a single model.
    /// New IDs guarantee that restoring a file cannot overwrite local work.
    static func decode(_ data: Data) throws -> [NotebookCopy] {
        guard data.count <= byteLimit else { throw OperationError.importError("Choose a notebook under 32 MB") }
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OperationError.importError("Choose a Math Zen JSON notebook or session")
        }
        if envelope["sessions"] == nil { return [try fromTerminal(TerminalDocument.decode(data))] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(MathCLISessionArchive.self, from: data)
        guard archive.version == 1, !archive.sessions.isEmpty, archive.sessions.count <= 500 else {
            throw OperationError.importError("This is not a supported Math Zen notebook archive")
        }
        let active = archive.sessions.firstIndex { $0.id == archive.selectedSessionID }
            ?? archive.sessions.firstIndex(where: \.isActive) ?? 0
        var copies = try archive.sessions.enumerated().map { index, source in
            let session = Session(name: source.name, createdAt: source.createdAt, isActive: source.isActive || index == active)
            if let seconds = source.clearedThroughSeconds { session.clearedThrough = try timestamp(seconds) }
            session.draft = source.draft
            if let data = source.graphDraft, GraphDraft.decode(data) == nil {
                throw OperationError.importError("This archive contains an invalid graph")
            }
            session.graphDraft = source.graphDraft
            session.calculatorMemory = source.calculatorMemory
            var values = source.values ?? [:]
            var definitions = source.definitions ?? [:]
            if index == 0 && source.values == nil {
                for (key, text) in archive.variables ?? [:] where key != "$" { values[key] = .legacy(text) }
            }
            if index == 0 && source.definitions == nil {
                for fn in archive.functions ?? [] { definitions[fn.name] = fn }
            }
            let entries = try source.commands.map { item in
                let date = try item.timestampSeconds.map(timestamp) ?? item.timestamp
                let payload = try item.value.map { try JSONEncoder().encode($0.checked()) }
                return HistoryEntry(command: item.command, result: item.result, timestamp: date,
                                    isBookmarked: item.isBookmarked, bookmarkName: item.bookmarkName, payload: payload)
            }
            if let count = source.clearedCount {
                guard (0...entries.count).contains(count) else {
                    throw OperationError.importError("Invalid cleared history position")
                }
                session.clearedSequence = count
            } else if let cutoff = session.clearedThrough {
                session.clearedSequence = entries.prefix { $0.timestamp <= cutoff }.count
            }
            return NotebookCopy(session: session, values: values, definitions: definitions, entries: entries)
        }
        if active != 0 {
            let selected = copies.remove(at: active)
            copies.insert(selected, at: 0)
        }
        return copies
    }

    nonisolated private static func timestamp(_ seconds: Double) throws -> Date {
        guard (-62_135_596_800.0..<253_402_300_800.0).contains(seconds) else {
            throw OperationError.importError("Invalid notebook timestamp")
        }
        return Date(timeIntervalSince1970: seconds)
    }

    static func restore(_ data: Data, to manager: SessionManager) throws {
        try restore(decode(data), to: manager)
    }

    static func restore(_ copies: [NotebookCopy], to manager: SessionManager) throws {
        for copy in copies {
            guard !copy.session.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  copy.session.name.count <= 512, (copy.session.draft?.utf8.count ?? 0) <= 65536,
                  copy.entries.count <= 100_000, copy.entries.allSatisfy({ $0.command.utf8.count <= 65536 }),
                  copy.values.count <= 4096, copy.definitions.count <= 1024 else {
                throw OperationError.importError("This notebook exceeds the import limits")
            }
            for (key, value) in copy.values {
                guard CommandText.valid(key) || key == "ans" else { throw OperationError.importError("Invalid variable name") }
                _ = try value.checked()
            }
            for (key, function) in copy.definitions {
                guard key == function.name, OperationRegistry.shared.getOperation(name: key) == nil else {
                    throw OperationError.importError("A function conflicts with a calculator command")
                }
                try CommandText.validate(function)
            }
            try copy.session.prepareMemory(values: copy.values, definitions: copy.definitions)
        }

        let context = manager.modelContext
        if context.hasChanges { try context.save() }
        var names = Set(manager.sessions.map { $0.name.lowercased() })
        for copy in copies {
            copy.session.name = SessionManager.unique(copy.session.name, among: names)
            names.insert(copy.session.name.lowercased())
            context.insert(copy.session)
            for (index, row) in copy.entries.enumerated() {
                row.sequenceNumber = index + 1
                row.session = copy.session
                context.insert(row)
            }
        }
        do { try context.save() }
        catch { context.rollback(); throw error }
        manager.didImport(copies.map(\.session))
    }
}
