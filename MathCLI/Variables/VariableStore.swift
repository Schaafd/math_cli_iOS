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
    private enum Change { case values, answer }
    private var changed = Set<Change>()
    private var damagedKeys = Set<String>()
    private(set) var warning: String?

    init(defaults: UserDefaults = WorkspaceDefaults.current) {
        self.defaults = defaults
        globals = read(persistentKey) ?? Self.legacy(defaults.dictionary(forKey: "MathCLI.PersistentVariables"))
        globals.removeValue(forKey: "ans")
    }

    private func key(_ id: UUID) -> String { "MathCLI.Values." + id.uuidString }
    private func answerKey(_ id: UUID) -> String { "MathCLI.Answer." + id.uuidString }

    func takeWarning() -> String? {
        defer { warning = nil }
        return warning
    }

    private func read(_ key: String) -> [String: OperationResult]? {
        guard let raw = defaults.object(forKey: key) else { return nil }
        if let data = raw as? Data,
           let values = try? JSONDecoder().decode([String: OperationResult].self, from: data) {
            return values
        }
        damagedKeys.insert(key)
        warning = "Some saved values couldn’t be opened. The original data has been preserved."
        return [:]
    }

    private static func legacy(_ raw: [String: Any]?) -> [String: OperationResult] {
        let values = (raw ?? [:]).compactMapValues { ($0 as? String).map { OperationResult.legacy($0) } }
        return values.filter { $0.key != "$" }
    }

    func values(for id: UUID) -> [String: OperationResult] {
        if id == session { return variables }
        var saved: [String: OperationResult]
        if let typed = read(key(id)) {
            saved = typed
        } else {
            let old = defaults.dictionary(forKey: "MathCLI.SessionVariables")
            saved = Self.legacy(old?[id.uuidString] as? [String: Any])
        }
        // Older archives stored ans inside the dictionary. An empty separate
        // answer explicitly clears it, including a previously imported value.
        if let value = read(answerKey(id)) { saved["ans"] = value["ans"] }
        return saved
    }

    func setSession(_ id: UUID) {
        guard id != session else { return }
        flush()
        variables = values(for: id)
        scopes.removeAll()
        session = id
    }

    func getCurrentSession() -> UUID? { session }

    private func save(_ values: [String: OperationResult], key: String) {
        do {
            let encoded = try JSONEncoder().encode(values)
            if damagedKeys.contains(key), let raw = defaults.object(forKey: key) {
                let original = key + ".previous"
                guard defaults.object(forKey: original) == nil else {
                    warning = "A saved value couldn’t be replaced safely. Export this notebook before closing."
                    return
                }
                defaults.set(raw, forKey: original)
                damagedKeys.remove(key)
            }
            defaults.set(encoded, forKey: key)
        } catch {
            warning = "A value couldn't be saved. Export your work before closing."
        }
    }

    func replace(_ values: [String: OperationResult], for id: UUID) {
        if id == session { variables = values }
        write(values, for: id, changes: [.values, .answer])
    }

    func removeSession(_ id: UUID) {
        if id == session {
            variables.removeAll()
            scopes.removeAll()
            changed.removeAll()
            session = nil
        }
        for name in [key(id), answerKey(id)] {
            defaults.removeObject(forKey: name)
            defaults.removeObject(forKey: name + ".previous")
            damagedKeys.remove(name)
        }
        if var legacy = defaults.dictionary(forKey: "MathCLI.SessionVariables"),
           legacy.removeValue(forKey: id.uuidString) != nil {
            defaults.set(legacy, forKey: "MathCLI.SessionVariables")
        }
    }

    func batch<T>(_ changes: () throws -> T) rethrows -> T {
        batchDepth += 1
        defer {
            batchDepth -= 1
            if batchDepth == 0 { flush() }
        }
        return try changes()
    }

    private func mark(_ name: String) {
        changed.insert(name == "ans" ? .answer : .values)
        if batchDepth == 0 { flush() }
    }

    private func flush() {
        guard !changed.isEmpty else { return }
        defer { changed.removeAll() }
        if let session { write(variables, for: session, changes: changed) }
    }

    private func write(_ values: [String: OperationResult], for id: UUID, changes: Set<Change>) {
        // Answer-only calculations should cost the same with a large matrix
        // in memory as with an empty workspace. Keep a separate small record.
        if changes.contains(.values) {
            var named = values
            named.removeValue(forKey: "ans")
            save(named, key: key(id))
            // Preserve the answer on first write after migrating a combined
            // record even if the change only deleted a named variable.
            if !changes.contains(.answer), defaults.object(forKey: answerKey(id)) != nil { return }
        }
        let result = values["ans"].map { ["ans": $0] } ?? [:]
        save(result, key: answerKey(id))
    }

    func set(name: String, value: OperationResult, persist: Bool = false) {
        let key = name == "$" ? "ans" : name
        let shared = persist && key.lowercased() != "ans"
        if shared {
            globals[key] = value
            save(globals, key: persistentKey)
            if variables.removeValue(forKey: key) != nil { mark(key) }
        }
        if !scopes.isEmpty {
            scopes[scopes.count - 1][key] = value
        } else if !shared {
            variables[key] = value
            mark(key)
        }
    }

    func get(name: String) -> OperationResult? {
        let key = name == "$" ? "ans" : name
        for scope in scopes.reversed() {
            if let value = scope[key] { return value }
        }
        return variables[key] ?? globals[key]
    }

    func unset(name: String) {
        if !scopes.isEmpty, scopes[scopes.count - 1].removeValue(forKey: name) != nil { return }
        // Removing a local override reveals, and never erases, its shared value.
        if variables.removeValue(forKey: name) != nil { mark(name) }
        else if globals.removeValue(forKey: name) != nil { save(globals, key: persistentKey) }
    }

    func getAllVariables() -> [String: OperationResult] {
        var result = globals.merging(variables) { _, local in local }
        for scope in scopes { result.merge(scope) { _, local in local } }
        return result
    }

    func getAllVariableNames() -> [String] { getAllVariables().keys.sorted() }
    var sharedValues: [String: OperationResult] { globals }
    func getPersistentVariableNames() -> [String] { globals.keys.sorted() }
    func exists(name: String) -> Bool { get(name: name) != nil }
    func pushScope() { scopes.append([:]) }
    func popScope() { _ = scopes.popLast() }
    func clearSessionVariables() {
        if !scopes.isEmpty {
            scopes[scopes.count - 1].removeAll()
            return
        }
        variables.removeAll()
        changed = [.values, .answer]
        if batchDepth == 0 { flush() }
    }

    func clearAll() {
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

    #if MATHCLI_PROBE
    // cfprefsd can cache the executable's preferences across processes on
    // macOS even when the test runner gives each one a different HOME.
    private static let probeDomain = "MathCLI.Probe." + UUID().uuidString
    static let current = UserDefaults(suiteName: probeDomain)!
    static func discardProbe() { current.removePersistentDomain(forName: probeDomain) }
    #else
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
    #endif
}
