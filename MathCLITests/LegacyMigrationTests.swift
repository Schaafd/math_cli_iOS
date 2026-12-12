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
