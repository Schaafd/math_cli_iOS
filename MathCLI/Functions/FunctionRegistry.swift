import Foundation

struct UserFunction: Codable, Equatable {
    let name: String
    let parameters: [String]
    let body: String
    let help: String?

    init(name: String, parameters: [String], body: String, help: String? = nil) {
        self.name = name
        self.parameters = parameters
        self.body = body
        self.help = help
    }
}

/// Functions belong to a notebook. Legacy global definitions remain available
/// until deleted, but parameters and new bodies never spill into another notebook.
final class FunctionRegistry {
    static let shared = FunctionRegistry()
    private var session: UUID?
    private var local: [String: UserFunction] = [:]
    private var globals: [String: UserFunction] = [:]
    private let defaults: UserDefaults
    private let legacyKey = "MathCLI.SessionFunctions"
    private let globalKey = "MathCLI.UserFunctions"

    init(defaults: UserDefaults = WorkspaceDefaults.current) {
        self.defaults = defaults
        globals = Self.read(defaults.array(forKey: globalKey))
    }

    private func key(_ id: UUID) -> String { "MathCLI.Functions." + id.uuidString }

    private static func read(_ values: [Any]?) -> [String: UserFunction] {
        var entries: [String: UserFunction] = [:]
        for case let row as [String: Any] in values ?? [] {
            guard let fn = row["name"] as? String, let params = row["parameters"] as? [String],
                  let body = row["body"] as? String else { continue }
            entries[fn] = UserFunction(name: fn, parameters: params, body: body, help: row["help"] as? String)
        }
        return entries
    }

    func functions(for id: UUID) -> [String: UserFunction] {
        if id == session { return local }
        return Self.read(defaults.array(forKey: key(id)) ?? defaults.dictionary(forKey: legacyKey)?[id.uuidString] as? [Any])
    }

    func setSession(_ id: UUID) {
        guard session != id else { return }
        local = functions(for: id)
        session = id
    }

    func removeSession(_ id: UUID) {
        defaults.removeObject(forKey: key(id))
        if var legacy = defaults.dictionary(forKey: legacyKey), legacy.removeValue(forKey: id.uuidString) != nil {
            defaults.set(legacy, forKey: legacyKey)
        }
        if session == id { session = nil; local.removeAll() }
    }

    func replace(_ definitions: [String: UserFunction], for id: UUID) {
        if session == id { local = definitions }
        defaults.set(Self.encode(definitions), forKey: key(id))
    }

    func getCurrentSession() -> UUID? { session }
    func getFunction(name: String) -> UserFunction? { local[name] ?? globals[name] }
    func exists(name: String) -> Bool { getFunction(name: name) != nil }
    var sharedDefinitions: [String: UserFunction] { globals }
    func getAllFunctionNames() -> [String] { Set(local.keys).union(globals.keys).sorted() }
    func getAllFunctions() -> [UserFunction] { getAllFunctionNames().compactMap { getFunction(name: $0) } }

    func define(name: String, parameters: [String], body: String, help: String? = nil) {
        let function = UserFunction(name: name, parameters: parameters, body: body, help: help)
        if session != nil {
            local[name] = function
        } else {
            globals[name] = function
        }
        save()
    }

    func undefine(name: String) {
        if local.removeValue(forKey: name) != nil { save() }
        else if globals.removeValue(forKey: name) != nil { defaults.set(Self.encode(globals), forKey: globalKey) }
    }

    func clearSessionFunctions() { local.removeAll(); save() }
    func clearAll() {
        globals.removeAll()
        defaults.removeObject(forKey: globalKey)
        clearSessionFunctions()
    }

    private func save() {
        if let session { defaults.set(Self.encode(local), forKey: key(session)) }
        else { defaults.set(Self.encode(globals), forKey: globalKey) }
    }

    private static func encode(_ functions: [String: UserFunction]) -> [[String: Any]] {
        functions.values.sorted { $0.name < $1.name }.map { f in
            var row: [String: Any] = ["name": f.name, "parameters": f.parameters, "body": f.body]
            if let help = f.help { row["help"] = help }
            return row
        }
    }

    func exportFunctions() -> [[String: Any]] { Self.encode(globals.merging(local) { _, value in value }) }

    func importFunctions(_ definitions: [[String: Any]], merge: Bool = true) {
        let decoded = Self.read(definitions)
        if session != nil { local = merge ? local.merging(decoded) { _, value in value } : decoded }
        else { globals = merge ? globals.merging(decoded) { _, value in value } : decoded }
        save()
    }
}
