//
//  NotebookTransfer.swift
//  MathCLI
//
//  View for browsing calculation history organized by sessions
//

import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

struct MathCLITextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .plainText] }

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
    // Older full-app backups stored these outside the sessions array.
    var variables: [String: String]?
    var functions: [UserFunction]?

    @MainActor
    init(sessions: [Session]) {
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

    @MainActor
    init(session: Session) {
        self.values = VariableStore.shared.values(for: session.id)
        self.definitions = FunctionRegistry.shared.functions(for: session.id)
        self.draft = session.draft
        self.id = session.id
        self.name = session.name
        self.createdAt = session.createdAt
        self.isActive = session.isActive
        self.commands = session.entries
            .sorted { $0.timestamp < $1.timestamp }
            .map { MathCLIHistoryEntrySnapshot(entry: $0) }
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
func makeMathCLIJSONDocument(from sessions: [Session]) throws -> MathCLITextDocument {
    let archive = MathCLISessionArchive(sessions: sessions)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(archive)
    return MathCLITextDocument(text: String(decoding: data, as: UTF8.self))
}

@MainActor
func makeMathCLIMarkdownDocument(from sessions: [Session]) -> MathCLITextDocument {
    let dateFormatter = ISO8601DateFormatter()
    var markdown = "# MathCLI Sessions\n\n"
    markdown += "Exported: \(dateFormatter.string(from: Date()))\n\n"

    for session in sessions.sorted(by: { $0.createdAt < $1.createdAt }) {
        markdown += "## \(session.name)\n\n"
        markdown += "- ID: `\(session.id.uuidString)`\n"
        markdown += "- Created: \(dateFormatter.string(from: session.createdAt))\n"
        markdown += "- Active: \(session.isActive ? "yes" : "no")\n\n"

        let entries = session.entries.sorted { $0.timestamp < $1.timestamp }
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
    static let byteLimit = 32 * 1024 * 1024

    /// Validate all rows and definitions before inserting a single model.
    /// New IDs guarantee that restoring a file cannot overwrite local work.
    static func decode(_ data: Data) throws -> [NotebookCopy] {
        guard data.count <= byteLimit else { throw OperationError.importError("Choose a notebook under 32 MB") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(MathCLISessionArchive.self, from: data)
        guard archive.version == 1, !archive.sessions.isEmpty, archive.sessions.count <= 500 else {
            throw OperationError.importError("This is not a supported Math CLI notebook archive")
        }
        return try archive.sessions.enumerated().map { index, source in
            let session = Session(name: source.name, createdAt: source.createdAt, isActive: source.isActive || index == 0)
            session.draft = source.draft
            var values = source.values ?? [:]
            var definitions = source.definitions ?? [:]
            if index == 0 && source.values == nil {
                for (key, text) in archive.variables ?? [:] where key != "$" { values[key] = .legacy(text) }
            }
            if index == 0 && source.definitions == nil {
                for fn in archive.functions ?? [] { definitions[fn.name] = fn }
            }
            let entries = try source.commands.map { item in
                let date = item.timestampSeconds.map { Date(timeIntervalSince1970: $0) } ?? item.timestamp
                let payload = try item.value.map { try JSONEncoder().encode($0.checked()) }
                return HistoryEntry(command: item.command, result: item.result, timestamp: date,
                                    isBookmarked: item.isBookmarked, bookmarkName: item.bookmarkName, payload: payload)
            }
            return NotebookCopy(session: session, values: values, definitions: definitions, entries: entries)
        }
    }

    static func restore(_ data: Data, to manager: SessionManager) throws {
        let copies = try decode(data)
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
        }

        let context = manager.modelContext
        if context.hasChanges { try context.save() }
        for copy in copies {
            context.insert(copy.session)
            for row in copy.entries {
                row.session = copy.session
                context.insert(row)
            }
        }
        do { try context.save() }
        catch { context.rollback(); throw error }
        for copy in copies {
            VariableStore.shared.replace(copy.values, for: copy.session.id)
            FunctionRegistry.shared.replace(copy.definitions, for: copy.session.id)
        }
        manager.didImport(copies.map(\.session))
    }
}
