import XCTest
import SwiftData
@testable import MathCLI

/// Keep the original persistent model shapes here. The test creates a real
/// SQLite store, closes it, then opens it with the shipping configuration.
private enum OriginalModels {
    @Model
    final class Session {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        var isActive: Bool
        @Relationship(deleteRule: .cascade, inverse: \HistoryEntry.session)
        var entries: [HistoryEntry] = []

        init(id: UUID) {
            self.id = id
            name = "Last year"
            createdAt = .now
            isActive = true
        }
    }

    @Model
    final class HistoryEntry {
        @Attribute(.unique) var id: UUID
        var command: String
        var result: String
        var timestamp: Date
        var isBookmarked: Bool
        var bookmarkName: String?
        var session: Session?

        init(session: Session) {
            id = UUID()
            command = "multiply 3 14"
            result = "42"
            timestamp = .now
            isBookmarked = true
            bookmarkName = "Keep me"
            self.session = session
        }
    }
}

@MainActor
final class LegacyMigrationTests: XCTestCase {
    func testLateWritesNeverUseATombstoneOrFallBackToLegacyDefaults() throws {
        let suite = "MathCLI.Detached." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let values = VariableStore(defaults: defaults)
        let functions = FunctionRegistry(defaults: defaults)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let store = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        let row = Session(name: "Offline")
        let context = store.mainContext
        context.insert(row)
        try context.save()
        let id = row.id
        values.setSession(id, memory: row)
        functions.setSession(id, memory: row)
        values.set(name: "ans", value: .integer(42))
        functions.define(name: "saved", parameters: ["x"], body: "x+2")
        let answer = try XCTUnwrap(row.answerData)
        let definitions = try XCTUnwrap(row.definitionsData)
        row.syncDeleted = true
        values.set(name: "ans", value: .integer(19))
        functions.define(name: "late", parameters: ["x"], body: "x+3")
        XCTAssertEqual(row.answerData, answer)
        XCTAssertEqual(row.definitionsData, definitions)
        XCTAssertNotNil(values.takeWarning())
        XCTAssertNotNil(functions.takeWarning())
        context.delete(row)
        try context.save()
        withExtendedLifetime(row) {
            values.set(name: "hidden", value: .integer(2))
            functions.clearSessionFunctions()
            XCTAssertNotNil(values.takeWarning())
            XCTAssertNotNil(functions.takeWarning())
        }
        XCTAssertTrue((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
        values.setSession(id)
        functions.setSession(id)
        values.set(name: "ans", value: .integer(3))
        functions.define(name: "again", parameters: ["x"], body: "x+4")
        XCTAssertEqual(VariableStore(defaults: defaults).values(for: id)["ans"]?.scalar, 3)
        XCTAssertEqual(FunctionRegistry(defaults: defaults).functions(for: id)["again"]?.body, "x+4")
    }

    func testUpgradeRetainsAnExistingNotebookAndBookmark() throws {
        let id = UUID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storeURL = folder.appendingPathComponent("before.store")
        try autoreleasepool {
            let config = ModelConfiguration(url: storeURL)
            let legacy = try ModelContainer(for: OriginalModels.Session.self, OriginalModels.HistoryEntry.self,
                                            configurations: config)
            let notebook = OriginalModels.Session(id: id)
            legacy.mainContext.insert(notebook)
            legacy.mainContext.insert(OriginalModels.HistoryEntry(session: notebook))
            try legacy.mainContext.save()
        }
        let config = ModelConfiguration(url: storeURL)
        let upgraded = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        let manager = SessionManager(modelContext: upgraded.mainContext)
        XCTAssertEqual(manager.currentSession?.id, id)
        XCTAssertEqual(manager.currentSession?.name, "Last year")
        XCTAssertEqual(manager.history.entries.count, 1)
        let kept = try XCTUnwrap(manager.history.getBookmarks().first)
        XCTAssertEqual(kept.copyText, "42")
        XCTAssertEqual(kept.bookmarkName, "Keep me")
        manager.draft = "ans +"
        manager.history.addEntry(command: "1 + 2", result: "3", value: .integer(3))
        XCTAssertEqual(manager.history.entries.first?.value?.scalar, 3)
        XCTAssertEqual(manager.history.entries.count, 2)
    }

    func testValuesDefinitionsAndAnswerReopenWithTheSQLiteNotebook() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("memory.store")
        let matrix = Array(repeating: (1...256).map { sin(Double($0)) }, count: 256)
        let defaults = WorkspaceDefaults.current
        let id = try autoreleasepool {
            let store = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: ModelConfiguration(url: url))
            let manager = SessionManager(modelContext: store.mainContext)
            let first = try XCTUnwrap(manager.currentSession)
            let model = CalculatorViewModel(sessions: manager)
            VariableStore.shared.set(name: "matrixValue", value: .matrix(matrix))
            model.edit("radius = 12")
            model.submit()
            model.edit("def twice x = multiply $x 2")
            model.submit()
            let unchanged = try XCTUnwrap(first.namedValuesData)
            for entry in manager.history.entries { entry.timestamp = Date(timeIntervalSince1970: 4_000_000_000) }
            model.clearDisplay()
            model.edit("twice $radius")
            model.submit()
            XCTAssertNil(model.error)
            XCTAssertEqual(first.namedValuesData, unchanged)
            XCTAssertNotNil(first.answerData)
            XCTAssertNotNil(first.definitionsData)
            XCTAssertNil(manager.history.saveError)
            for prefix in ["MathCLI.Values.", "MathCLI.Answer.", "MathCLI.Functions."] {
                XCTAssertNil(defaults.object(forKey: prefix + first.id.uuidString))
            }
            manager.createSession(name: "Other notebook")
            XCTAssertNil(VariableStore.shared.get(name: "matrixValue"))
            XCTAssertNil(FunctionRegistry.shared.getFunction(name: "twice"))
            // A backup must include memory even when the notebook is dormant.
            let snapshot = MathCLISessionSnapshot(session: first)
            XCTAssertEqual(snapshot.values?["ans"]?.scalar, 24)
            XCTAssertEqual(snapshot.definitions?["twice"]?.parameters, ["x"])
            return first.id
        }
        let reopened = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: ModelConfiguration(url: url))
        let manager = SessionManager(modelContext: reopened.mainContext)
        let first = try XCTUnwrap(manager.sessions.first { $0.id == id })
        manager.switchToSession(first)
        guard case .matrix(let copy) = VariableStore.shared.get(name: "matrixValue") else {
            return XCTFail("Missing stored matrix")
        }
        XCTAssertEqual(copy, matrix)
        let engine = OperationExecutor()
        XCTAssertEqual(try engine.execute(command: "ans + 1").scalar, 25)
        XCTAssertEqual(try engine.execute(command: "twice $radius").scalar, 24)
        XCTAssertEqual(manager.history.entries.first?.result, "24")
        XCTAssertEqual(manager.history.entries.compactMap(\.sequenceNumber), [3, 2, 1])
        let model = CalculatorViewModel(sessions: manager)
        XCTAssertEqual(model.visible.map(\.result), ["24"])
    }

    func testNotebookMemoryMigrationRecoveryAndExplicitClear() throws {
        let notebook = Session(name: "Upgrade")
        let id = notebook.id
        let suite = "MathCLI.Upgrade." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([id.uuidString: ["radius": "4.5", "ans": "2"]], forKey: "MathCLI.SessionVariables")
        defaults.set([id.uuidString: [["name": "twice", "parameters": ["x"], "body": "multiply $x 2"]]],
                     forKey: "MathCLI.SessionFunctions")
        let values = VariableStore(defaults: defaults)
        let functions = FunctionRegistry(defaults: defaults)
        values.setSession(id, memory: notebook)
        functions.setSession(id, memory: notebook)
        XCTAssertEqual(values.get(name: "radius")?.scalar, 4.5)
        XCTAssertEqual(values.get(name: "ans")?.scalar, 2)
        XCTAssertTrue(functions.exists(name: "twice"))
        values.clearSessionVariables()
        functions.clearSessionFunctions()
        XCTAssertTrue(VariableStore(defaults: defaults).values(for: id, memory: notebook).isEmpty)
        XCTAssertTrue(FunctionRegistry(defaults: defaults).functions(for: id, memory: notebook).isEmpty)

        notebook.namedValuesData = Data("unfinished values".utf8)
        notebook.definitionsData = Data("unfinished definitions".utf8)
        let recovered = VariableStore(defaults: defaults)
        let reopened = FunctionRegistry(defaults: defaults)
        recovered.setSession(id, memory: notebook)
        reopened.setSession(id, memory: notebook)
        XCTAssertNotNil(recovered.takeWarning())
        XCTAssertNotNil(reopened.takeWarning())
        recovered.set(name: "price", value: .integer(15))
        reopened.define(name: "triple", parameters: ["x"], body: "3*x")
        let backup = try PropertyListDecoder().decode([String: Data].self, from: XCTUnwrap(notebook.recoveryData))
        XCTAssertEqual(backup["MathCLI.Values." + id.uuidString], Data("unfinished values".utf8))
        XCTAssertEqual(backup["MathCLI.Functions." + id.uuidString], Data("unfinished definitions".utf8))
        XCTAssertEqual(VariableStore(defaults: defaults).values(for: id, memory: notebook)["price"]?.scalar, 15)
        XCTAssertEqual(FunctionRegistry(defaults: defaults).functions(for: id, memory: notebook)["triple"]?.body, "3*x")
    }

    func testAnswersUpdateIndependentlyAndDamagedValuesRemainRecoverable() throws {
        let id = UUID()
        let suite = "MathCLI.Storage." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "MathCLI.Values." + id.uuidString
        let previous: [String: OperationResult] = ["radius": .integer(4), "ans": .number(3)]
        let oldData = try JSONEncoder().encode(previous)
        defaults.set(oldData, forKey: key)
        let store = VariableStore(defaults: defaults)
        store.setSession(id)
        XCTAssertEqual(store.get(name: "ans")?.scalar, 3)
        store.set(name: "ans", value: .integer(10))
        XCTAssertEqual(defaults.data(forKey: key), oldData)
        let saved = VariableStore(defaults: defaults).values(for: id)
        XCTAssertEqual(saved["ans"]?.scalar, 10)
        XCTAssertEqual(saved["radius"]?.scalar, 4)
        store.unset(name: "ans")
        XCTAssertNil(VariableStore(defaults: defaults).values(for: id)["ans"])
        store.replace(previous, for: id)
        XCTAssertEqual(VariableStore(defaults: defaults).values(for: id)["ans"]?.scalar, 3)
        store.clearSessionVariables()
        XCTAssertTrue(VariableStore(defaults: defaults).values(for: id).isEmpty)

        let broken = Data("unfinished JSON".utf8)
        defaults.set(broken, forKey: key)
        let recovered = VariableStore(defaults: defaults)
        recovered.setSession(id)
        XCTAssertNotNil(recovered.takeWarning())
        XCTAssertNil(recovered.takeWarning())
        recovered.set(name: "ans", value: .integer(4))
        XCTAssertEqual(defaults.data(forKey: key), broken)
        recovered.set(name: "newValue", value: .number(3.5))
        XCTAssertEqual(defaults.data(forKey: key + ".previous"), broken)
        let newValues = VariableStore(defaults: defaults).values(for: id)
        XCTAssertEqual(newValues["newValue"]?.scalar, 3.5)
        XCTAssertEqual(newValues["ans"]?.scalar, 4)
        recovered.removeSession(id)
        XCTAssertNil(defaults.object(forKey: key + ".previous"))
        XCTAssertTrue(VariableStore(defaults: defaults).values(for: id).isEmpty)
    }

    func testOriginalVariableAndFunctionKeysMigrateLazily() throws {
        let id = UUID()
        let suite = "MathCLI.Migration." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([id.uuidString: ["radius": "4.5", "ans": "2", "$": "2"]], forKey: "MathCLI.SessionVariables")
        defaults.set([id.uuidString: [["name": "double", "parameters": ["x"], "body": "multiply $x 2"]]],
                     forKey: "MathCLI.SessionFunctions")
        let values = VariableStore(defaults: defaults)
        let functions = FunctionRegistry(defaults: defaults)
        values.setSession(id)
        functions.setSession(id)
        XCTAssertEqual(values.get(name: "radius")?.scalar, 4.5)
        XCTAssertEqual(values.get(name: "$")?.scalar, 2)
        XCTAssertTrue(functions.exists(name: "double"))
        values.set(name: "piCopy", value: .number(.pi))
        XCTAssertEqual(VariableStore(defaults: defaults).values(for: id)["piCopy"]?.scalar, .pi)
        functions.removeSession(id)
        values.removeSession(id)
        XCTAssertTrue(values.values(for: id).isEmpty)
        XCTAssertTrue(functions.functions(for: id).isEmpty)
    }
}
