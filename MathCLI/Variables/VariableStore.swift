import Foundation

/// Each notebook writes only its own typed values. The previous version stored
/// every session in a single defaults dictionary of six-place display strings.
final class VariableStore {
    static let shared = VariableStore()
    private let defaults: UserDefaults
    private let persistentKey = "MathCLI.TypedGlobals"
    private var session: UUID?
    private var variables: [String: OperationResult] = [:]
    private var globals: [String: OperationResult] = [:]
    private var scopes: [[String: OperationResult]] = []
    private var batchDepth = 0
    private var changed = false
    private(set) var warning: String?

    init(defaults: UserDefaults = WorkspaceDefaults.current) {
        self.defaults = defaults
        globals = read(persistentKey) ?? Self.legacy(defaults.dictionary(forKey: "MathCLI.PersistentVariables"))
    }

    private func key(_ id: UUID) -> String { "MathCLI.Values." + id.uuidString }

    private func read(_ key: String) -> [String: OperationResult]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do { return try JSONDecoder().decode([String: OperationResult].self, from: data) }
        catch { warning = "Some saved values could not be opened."; return nil }
    }

    private static func legacy(_ raw: [String: Any]?) -> [String: OperationResult] {
        let values = (raw ?? [:]).compactMapValues { ($0 as? String).map { OperationResult.legacy($0) } }
        return values.filter { $0.key != "$" }
    }

    func values(for id: UUID) -> [String: OperationResult] {
        if id == session { return variables }
        if let saved = read(key(id)) { return saved }
        let old = defaults.dictionary(forKey: "MathCLI.SessionVariables")
        return Self.legacy(old?[id.uuidString] as? [String: Any])
    }

    func setSession(_ id: UUID) {
        guard id != session else { return }
        variables = values(for: id)
        scopes.removeAll()
        session = id
    }

    func getCurrentSession() -> UUID? { session }

    private func save(_ values: [String: OperationResult], key: String) {
        do {
            defaults.set(try JSONEncoder().encode(values), forKey: key)
        } catch {
            warning = "A value couldn't be saved. Export your work before closing."
        }
    }

    func replace(_ values: [String: OperationResult], for id: UUID) {
        if id == session { variables = values }
        save(values, key: key(id))
    }

    func removeSession(_ id: UUID) {
        if id == session {
            variables.removeAll()
            scopes.removeAll()
            session = nil
        }
        defaults.removeObject(forKey: key(id))
        if var legacy = defaults.dictionary(forKey: "MathCLI.SessionVariables"),
           legacy.removeValue(forKey: id.uuidString) != nil {
            defaults.set(legacy, forKey: "MathCLI.SessionVariables")
        }
    }

    func batch<T>(_ changes: () throws -> T) rethrows -> T {
        batchDepth += 1
        defer {
            batchDepth -= 1
            if batchDepth == 0 && changed { flush() }
        }
        return try changes()
    }

    private func flush() {
        if batchDepth > 0 { changed = true; return }
        changed = false
        if let session { save(variables, key: key(session)) }
    }

    func set(name: String, value: OperationResult, persist: Bool = false) {
        let key = name == "$" ? "ans" : name
        if !scopes.isEmpty {
            scopes[scopes.count - 1][key] = value
            return
        }
        variables[key] = value
        if persist {
            globals[key] = value
            save(globals, key: persistentKey)
        }
        flush()
    }

    func get(name: String) -> OperationResult? {
        let key = name == "$" ? "ans" : name
        for scope in scopes.reversed() {
            if let value = scope[key] { return value }
        }
        return variables[key] ?? globals[key]
    }

    func unset(name: String) {
        if !scopes.isEmpty { scopes[scopes.count - 1].removeValue(forKey: name); return }
        variables.removeValue(forKey: name)
        if globals.removeValue(forKey: name) != nil { save(globals, key: persistentKey) }
        flush()
    }

    func getAllVariables() -> [String: OperationResult] {
        var result = globals.merging(variables) { _, local in local }
        for scope in scopes { result.merge(scope) { _, local in local } }
        return result
    }

    func getAllVariableNames() -> [String] { getAllVariables().keys.sorted() }
    func getPersistentVariableNames() -> [String] { globals.keys.sorted() }
    func exists(name: String) -> Bool { get(name: name) != nil }
    func pushScope() { scopes.append([:]) }
    func popScope() { _ = scopes.popLast() }
    func clearSessionVariables() { variables.removeAll(); flush() }

    func clearAll() {
        scopes.removeAll()
        clearSessionVariables()
        globals.removeAll()
        save(globals, key: persistentKey)
        defaults.removeObject(forKey: "MathCLI.PersistentVariables")
        defaults.removeObject(forKey: "MathCLI.PersistentKeys")
    }

    func persist(name: String) {
        if let value = get(name: name) { set(name: name, value: value, persist: true) }
    }

    func exportVariables() -> [String: String] { getAllVariables().mapValues(\.description) }

    func importVariables(_ source: [String: String], merge: Bool = true) {
        batch {
            if !merge { clearSessionVariables() }
            for (name, value) in source where name != "$" { set(name: name, value: .legacy(value)) }
        }
    }
}

extension OperationResult {
    static func legacy(_ text: String) -> OperationResult {
        if let integer = Int(text) { return .integer(integer) }
        if let n = Double(text), n.isFinite { return .number(n) }
        if let boolean = Bool(text) { return .boolean(boolean) }
        let data = Data(text.utf8)
        let decoder = JSONDecoder()
        if let matrix = try? decoder.decode([[Double]].self, from: data) { return .matrix(matrix) }
        if let array = try? decoder.decode([Double].self, from: data) { return .array(array) }
        if let string = try? decoder.decode(String.self, from: data) { return .string(string) }
        return .string(text)
    }
}

enum WorkspaceDefaults {
    #if DEBUG
    static var testingUI: Bool { ProcessInfo.processInfo.arguments.contains("-UITestMode") }
    static var hostingTests: Bool {
        guard !testingUI else { return false }
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil ||
            NSClassFromString("XCTestCase") != nil
    }
    #else
    static let testingUI = false
    static let hostingTests = false
    #endif

    static let current: UserDefaults = {
        #if DEBUG
        if testingUI || hostingTests {
            let suite = UserDefaults(suiteName: "MathCLI.tests." + UUID().uuidString) ?? .standard
            if ProcessInfo.processInfo.arguments.contains("-UITestDark") { suite.set("dark", forKey: "theme") }
            return suite
        }
        #endif
        return .standard
    }()
}
