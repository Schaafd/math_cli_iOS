import XCTest
import SwiftUI
import SwiftData
@testable import MathCLI

@MainActor
final class ExchangeTests: XCTestCase {
    // Like StorageRoot, own the SwiftData container for the entire session.
    private var retainedContainer: ModelContainer?

    private func manager() throws -> SessionManager {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        retainedContainer = container
        return SessionManager(modelContext: container.mainContext)
    }

    func testRoundTripThroughCalculatorAndBackToPython() async throws {
        let manager = try manager()
        let original = try XCTUnwrap(manager.currentSession)
        let model = CalculatorViewModel(sessions: manager)
        let example = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Bridge", withExtension: "json"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("From terminal.json")
        let output = folder.appendingPathComponent("From phone.json")
        try FileManager.default.copyItem(at: example, to: input)

        func submit(_ command: String) throws {
            model.edit(command)
            model.submit()
            if let error = model.error ?? manager.history.saveError {
                throw OperationError.executionError("\(command) · \(error)")
            }
        }
        try submit("import_session \"\(input.path)\"")
        let imported = try XCTUnwrap(manager.currentSession)
        XCTAssertNotEqual(original.id, imported.id)
        XCTAssertEqual(imported.name, "Bridge")
        XCTAssertEqual(manager.history.entries.count, 3)
        XCTAssertEqual(model.engine.lastResult.scalar, 24)
        try submit("ans + 1")
        XCTAssertEqual(model.last?.result, "25")
        try submit("def increment x = add $x 1")
        try submit("increment $radius")
        XCTAssertEqual(model.last?.result, "13")
        try submit("matrix 2 2 1 2 3 4 | set m")
        try submit("prime_factors 45")
        try submit("double $radius")
        try submit("ans + 1")
        manager.history.toggleBookmark(try XCTUnwrap(model.last))
        manager.switchToSession(original)
        XCTAssertFalse(FunctionRegistry.shared.exists(name: "increment"))
        manager.switchToSession(imported)
        XCTAssertEqual(model.engine.lastResult.scalar, 25)
        XCTAssertEqual(manager.history.getBookmarks().count, 1)
        // Compare the Files action with the explicit command. Only the
        // command should include the device's shared values by default.
        let variables = VariableStore.shared
        variables.set(name: "taxRate", value: .number(0.08), persist: true)
        defer { variables.unset(name: "taxRate") }
        let document = NotebookTransfer.terminal(imported)
        XCTAssertEqual(Set(document.values.keys), ["ans", "m", "radius"])
        XCTAssertEqual(Set(document.definitions.keys), ["double", "increment"])
        let local = try document.encoded()
        try await captureNotebook(model: model, manager: manager)
        try submit("export_session \"\(output.path)\"")
        let data = try Data(contentsOf: output)
        let result = try TerminalDocument.decode(data)
        XCTAssertEqual(result.history?.count, 10)
        XCTAssertEqual(result.history?.last?.bookmarked, true)
        XCTAssertEqual(result.values["ans"]?.scalar, 25)
        XCTAssertEqual(result.values["taxRate"]?.scalar, 0.08)
        let file = XCTAttachment(data: local, uniformTypeIdentifier: "public.json")
        file.name = "ReturnToTerminal"
        file.lifetime = .keepAlways
        add(file)
    }

    private func captureNotebook(model: CalculatorViewModel, manager: SessionManager) async throws {
        let size = CGSize(width: 390, height: 792)
        let palette = MathCLITheme.default.palette(.light)
        let calculator = CalculatorView()
            .environment(model)
            .environment(manager)
            .environment(\.palette, palette)
            .environment(\.horizontalSizeClass, .compact)
            .defaultAppStorage(WorkspaceDefaults.current)
            .frame(width: size.width, height: size.height)
        try await attachLayout(calculator, size: size, name: "43-bridge")
        let memory = NavigationStack { MemoryView().navigationTitle("Memory") }
            .environment(model)
            .environment(manager)
            .environment(\.palette, palette)
            .environment(\.colorScheme, .light)
            .environment(\.horizontalSizeClass, .compact)
            .defaultAppStorage(WorkspaceDefaults.current)
            .tint(palette.tint)
            .frame(width: size.width, height: size.height)
        try await attachLayout(memory, size: size, name: "44-bridge-memory")
    }

    func testTerminalJSONImportsAsNewNotebookWithoutRunningSavedCommands() throws {
        let manager = try manager()
        let first = try XCTUnwrap(manager.currentSession)
        let engine = OperationExecutor()
        _ = try engine.execute(command: "radius = 3")
        manager.draft = "3 +"
        let contents = Data(#"""
        {
          "version":"1.0", "name":"Bridge",
          "variables":{"radius":12,"ans":9.5,"flag":true,"tag":"123",
            "m":{"__math_cli_type__":"numpy.ndarray","dtype":"float64","data":[[1,2],[3,4]]},
            "z":{"__math_cli_type__":"complex","real":3,"imag":-4}},
          "functions":{"double":{"parameters":["x"],"body":"multiply $x 2","description":null}},
          "history":[
            {"command":"should_not_run = 100","timestamp":"2026-11-30T12:34:56.123456","result":100},
            {"command":"19 / 2","timestamp":"2026-11-30T12:34:57.123456","result":9.5,"bookmarked":true}
          ]
        }
        """#.utf8)
        try NotebookTransfer.restore(contents, to: manager)
        let imported = try XCTUnwrap(manager.currentSession)
        XCTAssertNotEqual(first.id, imported.id)
        XCTAssertEqual(imported.name, "Bridge")
        XCTAssertEqual(manager.history.entries.count, 2)
        XCTAssertEqual(manager.history.getBookmarks().count, 1)
        XCTAssertFalse(VariableStore.shared.exists(name: "should_not_run"))
        XCTAssertEqual(engine.lastResult.scalar, 9.5)
        XCTAssertEqual(try engine.execute(command: "double $radius").scalar, 24)
        XCTAssertEqual(try engine.execute(command: "det $m").scalar, -2)
        let transferred = try TerminalDocument.decode(NotebookTransfer.terminal(imported).encoded())
        XCTAssertEqual(transferred.history?.map(\.command), ["should_not_run = 100", "19 / 2"])
        if case .string(let text) = transferred.values["tag"] { XCTAssertEqual(text, "123") }
        else { XCTFail("Numeric text changed type") }
        if case .boolean(let flag) = transferred.values["flag"] { XCTAssertTrue(flag) }
        else { XCTFail("Boolean changed type") }
        if case .complex(let real, let imaginary) = transferred.values["z"] {
            XCTAssertEqual(real, 3)
            XCTAssertEqual(imaginary, -4)
        } else { XCTFail("Lost complex variable") }
        try NotebookTransfer.restore(contents, to: manager)
        XCTAssertEqual(manager.currentSession?.name, "Bridge (2)")
        manager.switchToSession(first)
        XCTAssertEqual(manager.draft, "3 +")
        XCTAssertEqual(engine.lastResult.scalar, 3)
        XCTAssertFalse(FunctionRegistry.shared.exists(name: "double"))
    }

    func testDamagedAndAmbiguousImportsDoNotChangeWorkspace() throws {
        let manager = try manager()
        let first = try XCTUnwrap(manager.currentSession)
        let engine = OperationExecutor()
        _ = try engine.execute(command: "radius = 3")
        for invalid in [
            #"{"variables":{"radius":42},"functions":{"bad":{"parameters":["x","x"],"body":"2*x"}}}"#,
            #"{"history":[{"command":"clear_vars"}]}"#,
            #"{"version":"8.0","variables":{"radius":42}}"#,
            #"{"workspace":{"variables":{"bad name":0}},"commands":[]}"#,
            #"{"version":1,"sessions":[]}"#,
            #"{"variables":{"n":{"__math_cli_type__":"float","value":"nan"}}}"#,
            #"{"not_a_notebook":true}"#
        ] {
            XCTAssertThrowsError(try NotebookTransfer.restore(Data(invalid.utf8), to: manager))
            XCTAssertEqual(manager.currentSession?.id, first.id)
            XCTAssertEqual(manager.sessions.count, 1)
            XCTAssertEqual(VariableStore.shared.get(name: "radius")?.scalar, 3)
        }
    }

    func testTypedTablesAndFactorKeysTravelBothWays() throws {
        let input = Data(#"""
        {"variables":{
            "factors":{"__math_cli_type__":"mapping","items":[[3,2],[7,1]]},
            "cities":{"__math_cli_type__":"pandas.DataFrame","columns":["tag","amount"],
                      "data":[["003",2],["001",4]],"index":["Oakland","Boston"]},
            "values":{"__math_cli_type__":"pandas.Series","name":"amount","index":["Oakland","Boston"],"data":[2,4]}
        }}
        """#.utf8)
        let record = try TerminalDocument.decode(input)
        guard case .integerMapping(let counts) = record.values["factors"],
              case .dataFrame(let series) = record.values["values"],
              case .dataFrame(var frame) = record.values["cities"] else { return XCTFail("Expected typed terminal data") }
        XCTAssertEqual(counts, [3: 2, 7: 1])
        XCTAssertEqual(series.columns, ["Index", "amount"])
        XCTAssertEqual(series.data[1], ["Boston", "4"])
        XCTAssertEqual(frame.data[0], ["Oakland", "003", "2"])
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: record.encoded()) as? [String: Any])
        let source = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
        XCTAssertEqual(root["variables"] as? NSDictionary, source["variables"] as? NSDictionary)
        frame.data[0][1] = "changed"
        XCTAssertNil(frame.terminalSource)
        let outgoing = try XCTUnwrap(TerminalDocument.object(.dataFrame(frame)) as? [String: Any])
        let edited = try XCTUnwrap(outgoing["data"] as? [[Any]])
        XCTAssertEqual(edited[0][1] as? String, "changed")
    }

    func testSharedValuesAreOptInAndCannotLeakAnotherNotebook() throws {
        let manager = try manager()
        let first = try XCTUnwrap(manager.currentSession)
        let engine = OperationExecutor()
        _ = try engine.execute(command: "persist sharedRate 1.5")
        defer { VariableStore.shared.unset(name: "sharedRate") }
        _ = try engine.execute(command: "budget = 400")
        _ = manager.createSession(name: "Second")
        _ = try engine.execute(command: "other = 12")
        let localOnly = NotebookTransfer.terminal(first)
        XCTAssertNil(localOnly.values["sharedRate"])
        let together = NotebookTransfer.terminal(first, includeShared: true)
        XCTAssertEqual(together.values["budget"]?.scalar, 400)
        XCTAssertEqual(together.values["sharedRate"]?.scalar, 1.5)
        XCTAssertNil(together.values["other"])
        let cleared = Data(#"{"name":"Clean","workspace":{"answer":null},"commands":[{"command":"clear_vars","result":"Cleared"}]}"#.utf8)
        XCTAssertNil(try TerminalDocument.decode(cleared).values["ans"])
    }

    func testImportRespectsExecutionOrderAcrossClockChangesAndTiedTimestamps() throws {
        let sessions = try manager()
        let original = try XCTUnwrap(sessions.currentSession)
        let model = CalculatorViewModel(sessions: sessions)
        // CLI history is ordered by execution. A clock correction, an hour
        // repeated at the end of daylight saving or a fast script can produce
        // decreasing or identical wall times.
        let input = Data(#"""
        {"name":"Travel","variables":{"ans":3},"functions":{},"history":[
            {"command":"1","timestamp":"2090-11-03T01:59:59","result":1},
            {"command":"ans + 1","timestamp":"2090-11-03T01:00:00","result":2},
            {"command":"ans + 1","timestamp":"2090-11-03T01:00:00","result":3}
        ]}
        """#.utf8)
        try NotebookTransfer.restore(input, to: sessions)
        let imported = try XCTUnwrap(sessions.currentSession)
        XCTAssertEqual(model.visible.map(\.result), ["3", "2", "1"])
        model.clearDisplay()
        model.edit("ans + 1")
        model.submit()
        XCTAssertEqual(model.visible.map(\.result), ["4"])
        sessions.switchToSession(original)
        sessions.switchToSession(imported)
        XCTAssertEqual(model.visible.map(\.result), ["4"])
        XCTAssertEqual(model.history.entries.map(\.result), ["4", "3", "2", "1"])
        let output = try NotebookTransfer.terminal(imported).encoded()
        let lines = try XCTUnwrap(TerminalDocument.decode(output).history)
        XCTAssertEqual(lines.compactMap { $0.value.scalar }, [1, 2, 3, 4])
        XCTAssertTrue(lines[0].timestamp > lines[1].timestamp)
        let archive = try makeMathCLIJSONDocument(from: [imported])
        try NotebookTransfer.restore(Data(archive.text.utf8), to: sessions)
        XCTAssertEqual(model.visible.map(\.result), ["4"])
        XCTAssertEqual(model.history.entries.map(\.result), ["4", "3", "2", "1"])
    }

    func testNamedSessionAndLegacyFileCompatibility() throws {
        let named = Data(#"{"name":"Original","workspace":{"variables":{"n":3},"functions":{},"answer":4},"commands":[]}"#.utf8)
        let record = try TerminalDocument.decode(named)
        XCTAssertEqual(record.values["ans"]?.scalar, 4)
        let old = Data(#"{"version":"1.0","functions":[{"name":"twice","parameters":["x"],"body":"2*x"}],"variables":{"r":"3.75"}}"#.utf8)
        let migrated = try TerminalDocument.decode(old)
        XCTAssertEqual(migrated.values["r"]?.scalar, 3.75)
        XCTAssertEqual(migrated.definitions["twice"]?.parameters, ["x"])
    }

    func testNativeBackupRestoresDraftTypedGraphAndIsolatedFunctions() throws {
        let manager = try manager()
        let model = CalculatorViewModel(sessions: manager)
        let first = try XCTUnwrap(manager.currentSession)
        for command in ["radius = 8", "def twice x = 2*x", "plot sin -2 2"] {
            model.edit(command)
            model.submit()
        }
        let recent = try XCTUnwrap(model.last)
        model.history.bookmark(entry: recent, name: "Graph")
        model.edit("radius +")
        let other = manager.createSession(name: "Next")
        model.edit("radius = 16")
        model.submit()
        XCTAssertFalse(FunctionRegistry.shared.exists(name: "twice"))
        let backup = try makeMathCLIJSONDocument(from: [first, other])
        try NotebookTransfer.restore(Data(backup.text.utf8), to: manager)
        XCTAssertEqual(manager.sessions.count, 4)
        XCTAssertEqual(manager.draft, "radius +")
        XCTAssertEqual(VariableStore.shared.get(name: "radius")?.scalar, 8)
        XCTAssertTrue(FunctionRegistry.shared.exists(name: "twice"))
        let graphEntry = try XCTUnwrap(manager.history.getBookmarks().first)
        XCTAssertEqual(graphEntry.bookmarkName, "Graph")
        guard case .plot(let plot) = graphEntry.value else { return XCTFail("Missing restored plot") }
        XCTAssertEqual(plot.points.count, 241)
        XCTAssertNotEqual(recent.id, graphEntry.id)
    }

    func testNativeBackupKeepsGraphAndMemoryWithoutChangingTerminalExchange() throws {
        let manager = try manager()
        let original = try XCTUnwrap(manager.currentSession)
        let legacy = try makeMathCLIJSONDocument(from: [original])
        let wire = NotebookTransfer.terminal(original)
        let graph = GraphDraft(curves: [CurveSpec(expression: "a*x+b")], a: 4, b: 3)
        original.graphDraft = try JSONEncoder().encode(graph)
        original.calculatorMemory = 2.75
        let backup = try makeMathCLIJSONDocument(from: [original])
        let terminal = try NotebookTransfer.terminal(original).encoded()
        XCTAssertFalse(String(decoding: terminal, as: UTF8.self).contains("graphDraft"))
        XCTAssertFalse(String(decoding: terminal, as: UTF8.self).contains("calculatorMemory"))
        XCTAssertEqual(try TerminalDocument.decode(terminal).name, wire.name)
        try NotebookTransfer.restore(Data(backup.text.utf8), to: manager)
        let restored = try XCTUnwrap(manager.currentSession)
        XCTAssertEqual(restored.calculatorMemory, 2.75)
        XCTAssertEqual(GraphDraft.decode(try XCTUnwrap(restored.graphDraft)), graph)
        try NotebookTransfer.restore(Data(legacy.text.utf8), to: manager)
        XCTAssertNil(manager.currentSession?.graphDraft)
        XCTAssertNil(manager.currentSession?.calculatorMemory)
        let damaged = try XCTUnwrap(original.graphDraft).base64EncodedString()
        let altered = backup.text.replacingOccurrences(of: damaged, with: Data("{}".utf8).base64EncodedString())
        XCTAssertNotEqual(backup.text, altered)
        XCTAssertThrowsError(try NotebookTransfer.restore(Data(altered.utf8), to: manager))
        original.graphDraft = Data("{}".utf8)
        XCTAssertThrowsError(try makeMathCLIJSONDocument(from: [original]))
    }

    func testBackupReopensSelectedNotebookAndRespectsClosedOnesAndClearedDisplay() throws {
        let manager = try manager()
        let original = try XCTUnwrap(manager.currentSession)
        let selected = manager.createSession(name: "Notebook B")
        manager.closeSession(original)
        let model = CalculatorViewModel(sessions: manager)
        model.edit("1 + 9")
        model.submit()
        model.clearDisplay()
        let next = manager.createSession(name: "Notebook C")
        manager.switchToSession(selected)
        let backup = try makeMathCLIJSONDocument(from: [next, original, selected], selected: selected.id)
        let data = Data(backup.text.utf8)
        try NotebookTransfer.restore(data, to: manager)
        XCTAssertEqual(manager.currentSession?.name, "Notebook B (2)")
        XCTAssertNotEqual(manager.currentSession?.id, selected.id)
        XCTAssertEqual(manager.sessions.first { $0.name == "Scratchpad (2)" }?.isActive, false)
        XCTAssertTrue(model.visible.isEmpty)
        XCTAssertEqual(manager.history.entries.first?.result, "10")
        XCTAssertEqual(VariableStore.shared.get(name: "ans")?.scalar, 10)
        model.edit("ans * 2")
        model.submit()
        XCTAssertEqual(model.visible.map(\.result), ["20"])

        let bad = backup.text.replacingOccurrences(of: #""clearedThroughSeconds":[0-9.]+"#,
                                                    with: #""clearedThroughSeconds":1e300"#,
                                                    options: .regularExpression)
        XCTAssertThrowsError(try NotebookTransfer.restore(Data(bad.utf8), to: manager))
        XCTAssertEqual(manager.sessions.count, 6)
        XCTAssertThrowsError(try makeMathCLIJSONDocument(from: []))
        XCTAssertThrowsError(try makeMathCLIJSONDocument(from: Array(repeating: original, count: 501)))
        original.draft = String(repeating: "9", count: 65_537)
        XCTAssertThrowsError(try makeMathCLIJSONDocument(from: [original]))
    }

    func testHistoryRetentionNeverEvictsBookmarksOrOtherNotebooks() throws {
        let manager = try manager()
        let original = try XCTUnwrap(manager.currentSession)
        let history = manager.history
        history.maxEntries = 1
        history.addEntry(command: "1+2", result: "3")
        history.bookmark(entry: try XCTUnwrap(history.entries.first), name: "Pinned")
        history.addEntry(command: "2+2", result: "4")
        history.addEntry(command: "3+2", result: "5")
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertEqual(history.getBookmarks().count, 1)
        let other = manager.createSession(name: "Next")
        history.addEntry(command: "6+2", result: "8")
        manager.switchToSession(original)
        XCTAssertEqual(history.entries.count, 2)
        history.clearHistory()
        XCTAssertEqual(history.entries.count, 1)
        manager.switchToSession(other)
        XCTAssertEqual(history.entries.first?.result, "8")
        manager.deleteSession(other)
        XCTAssertEqual(manager.currentSession?.id, original.id)
    }

    func testReopenUsesLastSelectedNotebookEvenIfAnotherIsNewer() throws {
        let manager = try manager()
        let original = try XCTUnwrap(manager.currentSession)
        manager.draft = "add 12"
        manager.createSession(name: "Second")
        manager.switchToSession(original)
        let reopened = SessionManager(modelContext: manager.modelContext)
        XCTAssertEqual(reopened.currentSession?.id, original.id)
        XCTAssertEqual(reopened.draft, "add 12")
    }
}
