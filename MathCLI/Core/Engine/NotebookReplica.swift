import Foundation
import CryptoKit

/// A file has exactly one writer. Replicas merge per field, never by file mtime.
/// Calculation IDs survive every exchange. Pins have their own clocks so a
/// bookmark edit cannot move a calculation to the end of a tape.
nonisolated struct NotebookReplica: Codable, Equatable, Sendable {
    struct Cell: Codable, Equatable, Sendable {
        let n: Int
        let by: String
        let text: String?  // Absent is a tombstone. Never infer a removal from a missing file.
    }

    enum Problem: LocalizedError {
        case invalid, collision, tooLarge, permission, downloading
        var errorDescription: String? {
            switch self {
            case .invalid: "A sync file is unreadable. Check the Math Zen folder and try again."
            case .collision: "Two changes have the same ID. Both originals have been kept."
            case .tooLarge: "Sync supports up to 500 notebooks, 32 MB each and 256 MB per folder."
            case .permission: "Choose your private Math Zen folder in iCloud Drive again."
            case .downloading: "Waiting for iCloud Drive to download your notebooks."
            }
        }
    }

    static let version = "mathcli-sync-1"
    static let limit = 32 * 1024 * 1024
    static let maxTick = 9_007_199_254_740_991
    let format: String
    let book: String
    var writer: String
    var cells: [String: Cell]

    init(book: UUID, writer: String) {
        self.format = Self.version
        self.book = book.syncID
        self.writer = writer
        cells = [:]
    }

    var filename: String { "mathcli-\(book)-\(writer).json" }

    static func matches(_ name: String) -> Bool {
        let parts = name.dropLast(5).split(separator: "-", omittingEmptySubsequences: false)
        return name.hasSuffix(".json") && parts.count == 3 && parts[0] == "mathcli" &&
            UUID(syncID: String(parts[1])) != nil && UUID(syncID: String(parts[2])) != nil
    }

    static func read(_ data: Data, named name: String? = nil) throws -> Self {
        guard data.count <= limit else { throw Problem.tooLarge }
        let packet = try JSONDecoder().decode(Self.self, from: data)
        guard name == nil || name == packet.filename else { throw Problem.invalid }
        try packet.validate()
        return packet
    }

    func validate() throws {
        guard format == Self.version, UUID(syncID: book) != nil, UUID(syncID: writer) != nil,
              cells["title"] != nil, cells.count <= 220_000 else { throw Problem.invalid }
        for (key, cell) in cells {
            guard cell.n > 0, cell.n <= Self.maxTick, UUID(syncID: cell.by) != nil else {
                throw Problem.invalid
            }
            if key == "title" { continue }
            let suffix = String(key.dropFirst(2))
            switch key.prefix(2) {
            case "r:", "b:": guard UUID(syncID: suffix) != nil else { throw Problem.invalid }
            case "v:", "f:": guard !suffix.isEmpty, suffix.utf8.count <= 512 else { throw Problem.invalid }
            default: throw Problem.invalid
            }
        }
    }

    func encoded() throws -> Data {
        try validate()
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= Self.limit else { throw Problem.tooLarge }
        return bytes
    }

    mutating func merge(_ other: Self) throws {
        guard book == other.book else { throw Problem.invalid }
        for (key, next) in other.cells {
            if let old = cells[key] {
                if (old.n, old.by) > (next.n, next.by) { continue }
                if old.n == next.n && old.by == next.by && old != next { throw Problem.collision }
            }
            cells[key] = next
        }
    }

    /// An ordered array is intentional. Clock order preserves equal or even
    /// reversed wall timestamps on imported rows and multi-line commands.
    mutating func edit(_ fields: [(String, String)], since seen: [String: String]) throws {
        var tick = cells.values.map(\.n).max() ?? 0
        var present = Set<String>()
        for (key, text) in fields {
            guard present.insert(key).inserted else { throw Problem.collision }
            if cells[key]?.text != nil && (key.hasPrefix("r:") || seen[key] == Self.digest(text)) { continue }
            tick += 1
            cells[key] = Cell(n: tick, by: writer, text: text)
        }
        for key in cells.keys.sorted() where !present.contains(key) && cells[key]?.text != nil {
            tick += 1
            cells[key] = Cell(n: tick, by: writer, text: nil)
        }
        guard tick <= Self.maxTick else { throw Problem.invalid }
    }

    static func digest(_ string: String) -> String {
        Data(SHA256.hash(data: Data(string.utf8))).base64EncodedString()
    }

    var isDeleted: Bool {
        !cells.contains { !$0.key.hasPrefix("b:") && $0.value.text != nil }
    }

    var rowIDs: [String] {
        cells.filter { $0.key.hasPrefix("r:") && $0.value.text != nil }.sorted {
            ($0.value.n, $0.value.by, $0.key) < ($1.value.n, $1.value.by, $1.key)
        }.map { String($0.key.dropFirst(2)) }
    }

    /// Local-only projection hashes prevent re-encoding a Python table, tuple
    /// or scalar just because the iPhone represents the same value differently.
    struct State: Codable, Equatable {
        let packet: NotebookReplica
        let seen: [String: String]

        init(packet: NotebookReplica, projection: [(String, String)]) {
            self.packet = packet
            var stamp: [String: String] = [:]
            for (key, body) in projection where !key.hasPrefix("r:") {
                stamp[key] = NotebookReplica.digest(body)
            }
            seen = stamp
        }
    }
}

nonisolated extension UUID {
    var syncID: String { uuidString.lowercased().replacingOccurrences(of: "-", with: "") }

    init?(syncID key: String) {
        guard key.utf8.count == 32, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var text = key
        for position in [20, 16, 12, 8] { text.insert("-", at: text.index(text.startIndex, offsetBy: position)) }
        self.init(uuidString: text)
    }
}

@MainActor
extension NotebookReplica {
    /// Payloads use the same tagged JSON as export_session. The receiving
    /// evaluator validates types and functions but never executes a saved row.
    func projection(_ document: TerminalDocument, ids: [String]) throws -> [(String, String)] {
        let entries = document.history ?? []
        guard ids.count == entries.count else { throw Problem.invalid }
        func encode(_ value: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }

        var fields = [("title", document.name)]
        for (key, value) in document.values.sorted(by: { $0.key < $1.key }) {
            fields.append(("v:" + key, try encode(TerminalDocument.object(value))))
        }
        for (key, value) in document.functionObject.sorted(by: { $0.key < $1.key }) {
            fields.append(("f:" + key, try encode(value)))
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for (id, line) in zip(ids, entries) {
            let key = "r:" + id
            if let original = cells[key]?.text {
                fields.append((key, original))
            } else {
                var row: [String: Any] = ["command": line.command, "timestamp": iso.string(from: line.timestamp),
                                          "result": try TerminalDocument.object(line.value)]
                if case .plot(let graph) = line.value {
                    row["ios_plot"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(graph))
                }
                fields.append((key, try encode(row)))
            }
            if line.bookmarked { fields.append(("b:" + id, line.bookmarkName ?? line.command)) }
        }
        return fields
    }

    func document(ids: [String]) throws -> TerminalDocument {
        let title = cells["title"]?.text ?? "Recovered notebook"
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 512,
              title.rangeOfCharacter(from: .controlCharacters) == nil else { throw Problem.invalid }
        func decode(_ string: String) throws -> Any {
            try JSONSerialization.jsonObject(with: Data(string.utf8), options: .fragmentsAllowed)
        }
        var values: [String: Any] = [:], functions: [String: Any] = [:]
        for (key, cell) in cells {
            guard let text = cell.text else { continue }
            if key.hasPrefix("v:") { values[String(key.dropFirst(2))] = try decode(text) }
            if key.hasPrefix("f:") { functions[String(key.dropFirst(2))] = try decode(text) }
        }
        var rows: [[String: Any]] = []
        for id in ids {
            guard let payload = cells["r:" + id]?.text,
                  var row = try decode(payload) as? [String: Any], row["timestamp"] is String else {
                throw Problem.invalid
            }
            let label = cells["b:" + id]?.text
            row["bookmarked"] = label != nil
            row["bookmark_name"] = label
            rows.append(row)
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "name": title, "variables": values, "answer": values["ans"] ?? NSNull(),
            "functions": functions, "history": rows,
        ] as [String: Any])
        return try TerminalDocument.decode(data)
    }
}
