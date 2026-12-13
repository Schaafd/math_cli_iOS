import XCTest
import SwiftData
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import CoreTransferable
@testable import MathCLI

@MainActor
private final class TestCredentials: SyncCredentials {
    var identifier: String? = "test-user"
    var authorized = true
    var locked = false
    var pauseNext = false
    var pending: CheckedContinuation<Bool, Never>?
    var duringCheck: (() throws -> Void)?
    func load() throws -> String? { identifier }
    func store(_ value: String?) throws {
        if locked { throw SyncIdentity.Problem.keychain }
        identifier = value
    }
    func verify(_ value: String) async throws -> Bool {
        let answer = authorized && value == "test-user"
        try duringCheck?()
        if pauseNext {
            pauseNext = false
            return await withCheckedContinuation { pending = $0 }
        }
        return answer
    }
}

@MainActor
final class DriveAndPaperTests: XCTestCase {
    private var retained: [ModelContainer] = []

    private func workspace() throws -> SessionManager {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        retained.append(container)
        let suite = "TestDrive." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return SessionManager(modelContext: container.mainContext, defaults: defaults, credentials: TestCredentials())
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testUnsignedAndRevokedAccountsCannotStartSyncOrReadTheFolder() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: config)
        let credentials = TestCredentials()
        credentials.identifier = nil
        let work = SessionManager(modelContext: container.mainContext, credentials: credentials)
        let folder = try temporaryDirectory()
        let model = CalculatorViewModel(sessions: work)
        model.edit("7 × 8")
        model.submit()
        XCTAssertEqual(model.last?.result, "56")
        do {
            try await work.drive.synchronize(in: folder)
            XCTFail("A signed-out user must not upload")
        } catch SyncIdentity.Problem.signInRequired {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try await work.drive.authorize("test-user")
        try await work.drive.synchronize(in: folder)
        XCTAssertTrue(work.drive.account.signedIn)
        let before = try DriveFiles(folder: folder).read()
        XCTAssertEqual(before.count, 1)
        credentials.authorized = false
        model.edit("ans + 1")
        model.submit()
        do {
            try await work.drive.synchronize(in: folder)
            XCTFail("A revoked user must not upload")
        } catch SyncIdentity.Problem.signInRequired {}
        XCTAssertNil(credentials.identifier)
        XCTAssertFalse(work.drive.account.signedIn)
        XCTAssertEqual(model.last?.result, "57")
        XCTAssertEqual(try DriveFiles(folder: folder).read(), before)
        credentials.authorized = true
        try await work.drive.authorize("test-user")
        work.drive.signOut()
        XCTAssertFalse(work.drive.account.signedIn)
        XCTAssertNil(credentials.identifier)
        XCTAssertFalse(work.drive.connected)
        XCTAssertEqual(model.last?.result, "57")
    }

    func testOfflineChecksPauseSyncAndLateRepliesCannotReverseSignOut() async throws {
        let credentials = TestCredentials()
        let account = SyncIdentity(credentials: credentials)
        await account.refresh()
        XCTAssertTrue(account.signedIn)
        credentials.duringCheck = { throw URLError(.notConnectedToInternet) }
        await account.refresh()
        XCTAssertFalse(account.signedIn)
        XCTAssertNotNil(account.issue)
        XCTAssertEqual(credentials.identifier, "test-user")
        credentials.duringCheck = nil
        await account.refresh()
        XCTAssertTrue(account.signedIn)
        XCTAssertNil(account.issue)

        // Deliver an authorization response calculated before sign-out.
        credentials.duringCheck = { [weak account] in account?.signOut() }
        await account.refresh()
        XCTAssertFalse(account.signedIn)
        XCTAssertNil(credentials.identifier)
        do {
            try await account.authorize("test-user")
            XCTFail("The old response must not save the identifier again")
        } catch SyncIdentity.Problem.signInRequired {}
        XCTAssertFalse(account.signedIn)
        XCTAssertFalse(account.checking)
        XCTAssertNil(credentials.identifier)
    }

    func testExpiredChecksAndLockedKeychainCannotReconnectAnOldAccount() async throws {
        let suite = "MathCLI.Offline." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = TestCredentials()
        defaults.set(Data([1]), forKey: "MathCLI.DriveBookmark")
        let drive = NotebookDrive(defaults: defaults, credentials: credentials)
        credentials.pauseNext = true
        let checking = Task { await drive.check() }
        let deadline = ContinuousClock.now + .seconds(3)
        while credentials.pending == nil && ContinuousClock.now < deadline { await Task.yield() }
        let reply = try XCTUnwrap(credentials.pending)
        credentials.pending = nil
        XCTAssertTrue(drive.busy)
        await drive.account.refresh()
        credentials.duringCheck = { throw URLError(.notConnectedToInternet) }
        await drive.account.refresh()
        XCTAssertFalse(drive.account.signedIn)
        reply.resume(returning: true)
        await checking.value
        XCTAssertFalse(drive.account.signedIn)
        XCTAssertNotNil(drive.account.issue)

        credentials.duringCheck = nil
        try await drive.authorize("test-user")
        XCTAssertTrue(drive.account.signedIn)
        XCTAssertFalse(drive.connected)
        XCTAssertNil(defaults.data(forKey: "MathCLI.DriveBookmark"))
        credentials.locked = true
        drive.signOut()
        XCTAssertFalse(drive.account.signedIn)
        XCTAssertNotNil(drive.account.issue)
        let reopened = NotebookDrive(defaults: defaults, credentials: credentials)
        await reopened.account.refresh()
        XCTAssertFalse(reopened.account.signedIn)
        credentials.locked = false
        await reopened.account.refresh()
        XCTAssertFalse(reopened.account.signedIn)
        XCTAssertNil(credentials.identifier)
        try await reopened.authorize("test-user")
        XCTAssertTrue(reopened.account.signedIn)
    }

    func testARealDeviceReplicaCanContinueInTheTerminal() async throws {
        let folder = try temporaryDirectory()
        let work = try workspace()
        let model = CalculatorViewModel(sessions: work)
        let book = try XCTUnwrap(work.currentSession)
        work.renameSession(book, newName: "Orchard")
        XCTAssertFalse(work.drive.connected)
        for command in ["width = 12", "def twice x = multiply $x 2", "twice $width"] {
            model.edit(command)
            model.submit()
            XCTAssertNil(model.error)
        }
        work.history.bookmark(entry: try XCTUnwrap(model.last), name: "Span")
        work.draft = "private unsent draft"
        VariableStore.shared.set(name: "onlyOnPhone", value: .number(42), persist: true)
        defer { VariableStore.shared.unset(name: "onlyOnPhone") }
        try await work.drive.synchronize(in: folder)
        let packets = try DriveFiles(folder: folder).read()
        let packet = try XCTUnwrap(packets[book.id.syncID]?[work.drive.writer])
        XCTAssertEqual(packet.rowIDs.count, 3)
        XCTAssertNil(packet.cells["v:onlyOnPhone"])
        let data = try packet.encoded()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(work.draft))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "DriveToTerminal"
        attachment.lifetime = .keepAlways
        add(attachment)
        try await work.drive.synchronize(in: folder)
        XCTAssertEqual(try DriveFiles(folder: folder).read(), packets)
        work.drive.disconnect()
        XCTAssertNil(work.drive.lastCheck)
        XCTAssertEqual(work.history.entries.count, 3)
    }

    func testOfflineDeletionSurvivesReopeningTheSQLiteStore() async throws {
        let folder = try temporaryDirectory()
        let file = try temporaryDirectory().appendingPathComponent("workspace.store")
        let suite = "TestDrive." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let bookID: UUID, savedID: UUID, removedID: UUID
        let writer: String
        do {
            let store = try ModelContainer(for: Session.self, HistoryEntry.self,
                                           configurations: ModelConfiguration(url: file))
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let manager = SessionManager(modelContext: store.mainContext, defaults: defaults, credentials: TestCredentials())
            bookID = try XCTUnwrap(manager.currentSession).id
            writer = manager.drive.writer
            manager.history.addEntry(command: "2 * 3", result: "6", value: .integer(6))
            let kept = try XCTUnwrap(manager.history.entries.first)
            savedID = kept.id
            manager.history.bookmark(entry: kept, name: "Keep this one")
            manager.history.addEntry(command: "2 * 3", result: "6", value: .integer(6))
            let removed = try XCTUnwrap(manager.history.entries.first)
            removedID = removed.id
            try await manager.drive.synchronize(in: folder)
            // Quit after saving locally, while the Drive file still has both rows.
            manager.history.deleteEntry(removed)
            XCTAssertNil(manager.history.saveError)
        }
        let drive = DriveFiles(folder: folder)
        let old = try XCTUnwrap(drive.read()[bookID.syncID]?[writer])
        XCTAssertEqual(old.rowIDs, [savedID.syncID, removedID.syncID])
        let reopened = try ModelContainer(for: Session.self, HistoryEntry.self,
                                         configurations: ModelConfiguration(url: file))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let manager = SessionManager(modelContext: reopened.mainContext, defaults: defaults, credentials: TestCredentials())
        XCTAssertEqual(manager.drive.writer, writer)
        XCTAssertEqual(manager.currentSession?.id, bookID)
        XCTAssertNotNil(manager.currentSession?.syncData)
        try await manager.drive.synchronize(in: folder)
        XCTAssertEqual(manager.history.entries.map(\.id), [savedID])
        XCTAssertEqual(manager.history.getBookmarks().first?.bookmarkName, "Keep this one")
        let updated = try XCTUnwrap(drive.read()[bookID.syncID]?[writer])
        XCTAssertEqual(updated.rowIDs, [savedID.syncID])
        let deletion = try XCTUnwrap(updated.cells["r:" + removedID.syncID])
        XCTAssertNil(deletion.text)
        try await manager.drive.synchronize(in: folder)
        XCTAssertEqual(try drive.read()[bookID.syncID]?[writer], updated)
    }

    func testOfflineEditsMergeByIdentityAndDeletesDoNotResurrect() async throws {
        let folder = try temporaryDirectory()
        let first = try workspace()
        let original = try XCTUnwrap(first.currentSession)
        first.renameSession(original, newName: "Kitchen")
        first.draft = "leave me here"
        first.history.addEntry(command: "3 * 4", result: "12", value: .number(12))
        let initial = try XCTUnwrap(first.history.entries.first)
        VariableStore.shared.set(name: "width", value: .number(12))
        VariableStore.shared.set(name: "ans", value: .number(12))
        try await first.drive.synchronize(in: folder)
        let second = try workspace()
        try await second.drive.synchronize(in: folder)
        let other = try XCTUnwrap(second.sessions.first { $0.id == original.id })
        second.switchToSession(other)
        XCTAssertEqual(VariableStore.shared.get(name: "width")?.scalar, 12)
        XCTAssertTrue(second.draft.isEmpty)
        second.renameSession(other, newName: "Counter")
        second.history.bookmark(entry: try XCTUnwrap(second.history.entries.first), name: "Original")
        second.history.addEntry(command: "6 * 2", result: "12", value: .number(12))
        VariableStore.shared.set(name: "right", value: .number(20))
        first.switchToSession(original)
        first.history.addEntry(command: "6 * 2", result: "12", value: .number(12))
        VariableStore.shared.set(name: "left", value: .number(10))
        try await first.drive.synchronize(in: folder)
        try await second.drive.synchronize(in: folder)
        try await first.drive.synchronize(in: folder)
        let ids = original.orderedEntries.map(\.id)
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertEqual(ids, other.orderedEntries.map(\.id))
        XCTAssertEqual(initial.bookmarkName, "Original")
        XCTAssertEqual(original.name, "Counter")
        XCTAssertEqual(first.draft, "leave me here")
        XCTAssertEqual(VariableStore.shared.get(name: "left")?.scalar, 10)
        XCTAssertEqual(VariableStore.shared.get(name: "right")?.scalar, 20)
        first.history.clearHistory()
        try await first.drive.synchronize(in: folder)
        try await second.drive.synchronize(in: folder)
        XCTAssertEqual(second.history.entries.map(\.id), [initial.id])
        let originalID = original.id
        second.deleteSession(other)
        try await second.drive.synchronize(in: folder)
        try await first.drive.synchronize(in: folder)
        try await second.drive.synchronize(in: folder)
        XCTAssertFalse(first.sessions.contains { $0.id == originalID })
        XCTAssertFalse(second.sessions.contains { $0.id == originalID })
        XCTAssertNotNil(first.currentSession)
        let deleted = try XCTUnwrap(DriveFiles(folder: folder).read()[originalID.syncID]?[first.drive.writer])
        XCTAssertTrue(deleted.cells.values.allSatisfy { $0.text == nil })
    }

    func testIncomingRenameReservesTheNameOfALaterLocalNotebook() async throws {
        let folder = try temporaryDirectory()
        let first = try workspace()
        let book = try XCTUnwrap(first.currentSession)
        first.renameSession(book, newName: "Garage")
        try await first.drive.synchronize(in: folder)
        let second = try workspace()
        try await second.drive.synchronize(in: folder)
        let incoming = try XCTUnwrap(second.sessions.first { $0.id == book.id })
        second.renameSession(incoming, newName: "Roof")
        let local = first.createSession(name: "Roof")
        try await second.drive.synchronize(in: folder)
        try await first.drive.synchronize(in: folder)
        XCTAssertEqual(local.name, "Roof")
        XCTAssertEqual(book.name, "Roof (2)")
        XCTAssertEqual(first.currentSession?.id, local.id)
        try await first.drive.synchronize(in: folder)
        XCTAssertEqual(Set(first.sessions.map(\.name)).count, first.sessions.count)
    }

    func testUnseenCalculationSurvivesOfflineNotebookDeletion() async throws {
        let folder = try temporaryDirectory()
        let first = try workspace()
        let original = try XCTUnwrap(first.currentSession)
        first.history.addEntry(command: "20 + 1", result: "21", value: .number(21))
        try await first.drive.synchronize(in: folder)
        let second = try workspace()
        try await second.drive.synchronize(in: folder)
        let incoming = try XCTUnwrap(second.sessions.first { $0.id == original.id })
        second.switchToSession(incoming)
        second.history.addEntry(command: "30 + 1", result: "31", value: .number(31))
        first.deleteSession(original)
        try await first.drive.synchronize(in: folder)
        try await second.drive.synchronize(in: folder)
        try await first.drive.synchronize(in: folder)
        let recovered = try XCTUnwrap(first.sessions.first { $0.id == incoming.id })
        XCTAssertEqual(recovered.name, "Recovered notebook")
        XCTAssertEqual(recovered.orderedEntries.map(\.command), ["30 + 1"])
        XCTAssertEqual(incoming.orderedEntries.map(\.id), recovered.orderedEntries.map(\.id))
        try await first.drive.synchronize(in: folder)
        try await second.drive.synchronize(in: folder)
        XCTAssertEqual(incoming.name, recovered.name)
        XCTAssertEqual(incoming.entries.count, 1)
    }

    func testBadFileCannotEraseOrOverwriteLocalWork() async throws {
        let folder = try temporaryDirectory()
        let first = try workspace()
        first.history.addEntry(command: "8/2", result: "4", value: .number(4))
        try await first.drive.synchronize(in: folder)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { NotebookReplica.matches($0.lastPathComponent) })
        let broken = Data("incomplete".utf8)
        try broken.write(to: file)
        do {
            try await first.drive.synchronize(in: folder)
            XCTFail("Rejected input expected")
        } catch {
            XCTAssertEqual(try Data(contentsOf: file), broken)
            XCTAssertEqual(first.history.entries.first?.result, "4")
        }
    }

    func testFourPapersRenderMatchingPagesAndWithholdUnselectedValues() async throws {
        let rows = (1...32).map { SharedCalculation(expression: "pi * \($0)^2", answer: "private \($0)") }
        for style in PaperStyle.allCases {
            let paper = try PaperDocument(rows: rows, style: style, answers: false)
            XCTAssertGreaterThan(paper.pages.count, 1)
            let lines = paper.pages.flatMap(\.lines)
            XCTAssertTrue(lines.allSatisfy { !$0.answer && !$0.text.contains("private") })
            XCTAssertEqual(lines.filter { $0.index > 0 }.count, rows.count)
            XCTAssertTrue(lines.first?.text.contains("π × 1²") == true)
            let image = try PaperImage(image: paper.image(page: 0))
            let bytes: Data, pdf: Data
            if #available(iOS 18.2, *) {
                bytes = try await image.exported(as: .png)
                pdf = try await PaperPDF(document: paper).exported(as: .pdf)
            } else {
                // Older systems can still share these representations using
                // ShareLink, but have no direct Transferable export API.
                bytes = try image.png()
                pdf = try paper.pdf()
            }
            let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
            XCTAssertEqual(CGImageSourceGetCount(source), 1)
            let provider = try XCTUnwrap(CGDataProvider(data: pdf as CFData))
            XCTAssertEqual(CGPDFDocument(provider)?.numberOfPages, paper.pages.count)
            XCTAssertThrowsError(try paper.image(page: paper.pages.count))
        }
    }

    func testLongTextIsNeverEllipsizedAndDraftIsNotEvaluated() throws {
        let answer = String(repeating: "1234567890", count: 300)
        let rows = [SharedCalculation(expression: "save_data 'not/a/file'", answer: answer)]
        let paper = try PaperDocument(rows: rows, style: .receipt)
        let lines = paper.pages.flatMap(\.lines)
        XCTAssertEqual(lines.filter(\.answer).map(\.text).joined(), "= " + answer)
        XCTAssertGreaterThan(paper.pages.count, 1)
        XCTAssertEqual(EquationFormat.pretty.equation(rows[0].expression), rows[0].expression)
        XCTAssertEqual(EquationFormat.latex.equation("sqrt(9) + a^2"), "\\sqrt{9} + a^{2}")
        XCTAssertEqual(EquationFormat.markdown.equation("a^2"), "$a^{2}$")
        XCTAssertEqual(EquationFormat.plain.equation("2**2", answer: "4"), "2**2 = 4")
        XCTAssertEqual(EquationFormat.pretty.equation("x = 5", answer: "5"), "x = 5")
        let assigned = try PaperDocument(rows: [.init(expression: "x = 5", answer: "5")], style: .printer)
        XCTAssertEqual(assigned.pages.flatMap(\.lines).map(\.text), ["x = 5"])
        XCTAssertEqual(EquationFormat.latex.equation("2^−3"), "2^{-3}")
        XCTAssertEqual(EquationFormat.pretty.equation("2^−3"), "2⁻³")
        XCTAssertEqual(EquationFormat.latex.equation("x⁻¹²"), "x^{-12}")
        XCTAssertEqual(EquationFormat.pretty.equation("x ^ -3"), "x⁻³")
        XCTAssertEqual(EquationFormat.latex.equation("2^3^2"), "2^{3^{2}}")
        XCTAssertEqual(EquationFormat.latex.equation("x^-(1+2)"), "x^{-(1+2)}")
        XCTAssertEqual(EquationFormat.pretty.equation("\"x ^ 2\""), "\"x ^ 2\"")
    }
}
