import Foundation

enum ScriptSource {
    static func load(_ url: URL) throws -> String {
        let data = try WorkspaceFiles.read(url, limit: 65536)
        guard let text = String(data: data, encoding: .utf8) else { throw OperationError.importError("Use a UTF-8 script") }
        return text.first == "\u{feff}" ? String(text.dropFirst()) : text
    }
}

/// File arguments are relative to the application's Documents folder on iOS.
/// Only user-selected documents are read outside it, by the file importer.
enum WorkspaceFiles {
    static func resolve(_ path: String) throws -> URL {
        guard !path.isEmpty, !path.contains("\0") else { throw OperationError.invalidValue("Enter a file name") }
        let manager = FileManager.default
        #if os(iOS)
        let directory = try manager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let result = URL(fileURLWithPath: path, relativeTo: directory).standardizedFileURL.resolvingSymlinksInPath()
        let allowed = [directory, manager.temporaryDirectory].map { $0.resolvingSymlinksInPath().path + "/" }
        guard allowed.contains(where: { result.path.hasPrefix($0) }) else {
            throw OperationError.invalidValue("Choose a file inside Math Zen in Files")
        }
        return result
        #else
        return URL(fileURLWithPath: path).standardizedFileURL
        #endif
    }

    static func read(_ url: URL, limit: Int = 8_388_608) throws -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw OperationError.fileNotFound(url.lastPathComponent) }
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw OperationError.importError("This file is too large") }
        return data
    }
}

struct RunOperation: MathOperation {
    static let name = "run"
    static let arguments = ["filepath", "verbose"]
    static let help = "Run a UTF-8 script. Add true to see each step."
    static let category = OperationCategory.scripts
    static func execute(args: [Any]) throws -> OperationResult {
        guard let path = args.first as? String else { throw OperationError.invalidValue("Enter a file name") }
        let option = args.count == 2 ? " " + String(describing: args[1]) : ""
        return try OperationExecutor().execute(command: "run " + String(decoding: JSONEncoder().encode(path), as: UTF8.self) + option)
    }
}

struct EvalOperation: MathOperation {
    static let name = "eval"
    static let arguments = ["expression"]
    static let help = "Evaluate a quoted list of calculations separated by semicolons"
    static let category = OperationCategory.scripts
    static func execute(args: [Any]) throws -> OperationResult {
        guard let value = args.first as? String else { throw OperationError.invalidValue("Enter a calculation") }
        return try OperationExecutor().execute(command: "eval " + String(decoding: JSONEncoder().encode(value), as: UTF8.self))
    }
}
