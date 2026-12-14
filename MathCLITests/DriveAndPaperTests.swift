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

    func testDisplayMathRespectsTheCalculatorGrammarAndOriginalPrecision() {
        func check(_ text: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(LaTeXEquation(.init(expression: text)).source, expected, text, file: file, line: line)
        }
        check("(1 + sqrt(5)) / 2", #"\frac{1 + \sqrt{5}}{2}"#)
        check("1/(2/3)", #"\frac{1}{\frac{2}{3}}"#)
        check("2^3^2", "2^{3^{2}}")
        check("(2^3)^2", #"\left(2^{3}\right)^{2}"#)
        check("(-3)^2", #"\left(-3\right)^{2}"#)
        check("-(1+2)^2", #"-\left(1 + 2\right)^{2}"#)
        check("3-(1-2)", #"3 - \left(1 - 2\right)"#)
        check("sin(to_radians(30))", #"\sin\left(30^{\circ}\right)"#)
        check("sqrt(x² + y²)", #"\sqrt{x^{2} + y^{2}}"#)
        check("3.0000000000000001e-12", #"3.0000000000000001 \times 10^{-12}"#)
        check("divide 31 8", #"\frac{31}{8}"#)
        check("x = 1/2", #"x = \frac{1}{2}"#)
        check("log(81,3)", #"\log_{3}\left(81\right)"#)
        check("combinations(8,2)", #"\binom{8}{2}"#)
        check("[[1,2],[3,4]]", #"\begin{bmatrix}1 & 2 \\ 3 & 4\end{bmatrix}"#)
        check("sin -2", #"\sin\left(-2\right)"#)
        check("log (81,3)", #"\log_{3}\left(81\right)"#)
        check("mod 11 7", #"11 \bmod 7"#)
        check("std_dev 1 2 3", #"\operatorname{std\_dev}\left(1, 2, 3\right)"#)
        check("sin (x + 2)", #"\sin\left(x + 2\right)"#)
        check("$$x^2+y^2=z^2$$", "x^2+y^2=z^2")
        check("x_{1}=x^{2}", "x_{1}=x^{2}")
        check(#"\begin{bmatrix}1&2\\3&4\end{bmatrix}"#, #"\begin{bmatrix}1&2\\3&4\end{bmatrix}"#)
        check(#"\begin{gathered}1+2=3\\2+2=4\end{gathered}"#, #"\begin{gathered}1+2=3\\2+2=4\end{gathered}"#)
        check(#"\begin{aligned}x&=4\\y&=8\end{aligned}"#, #"\begin{aligned}x&=4\\y&=8\end{aligned}"#)
        check("cos(2*πx)", #"\cos\left(2 \times \pi \times x\right)"#)
        check("x(t) = cos(t)", #"x\left(t\right) = \cos\left(t\right)"#)
        check("r = cos(3*theta)", #"r = \cos\left(3 \times \theta\right)"#)
        check("integrate 'x^2' 0 3", #"\int_{0}^{3} x^{2}\,\mathrm{d}x"#)
        check("integrate_symbolic 'sin(x)' x", #"\int \sin\left(x\right)\,\mathrm{d}x"#)
        check("derivative 'x^3 + 2*x' x", #"\frac{\mathrm{d}}{\mathrm{d}x}\left(x^{3} + 2 \times x\right)"#)
        check("derivative2 'x^3' x", #"\frac{\mathrm{d}^{2}}{\mathrm{d}x^{2}}x^{3}"#)
        check("limit 'sin(x)/x' x 0", #"\lim_{x\to 0} \frac{\sin\left(x\right)}{x}"#)
        check("partial 'x*y' x", #"\frac{\partial}{\partial x}\left(x \times y\right)"#)
        check("derivative 'x*x' x", #"\frac{\mathrm{d}}{\mathrm{d}x}\left(x \times x\right)"#)
        check("derivative2 '-x^3' x", #"\frac{\mathrm{d}^{2}}{\mathrm{d}x^{2}}\left(-x^{3}\right)"#)
        check("𝜃^2 + α", #"\theta^{2} + \alpha"#)
        check("(1/3)^2", #"\left(\frac{1}{3}\right)^{2}"#)
        check("derivative 3 2 4", #"\left.\frac{\mathrm{d}}{\mathrm{d}x}\left(3\,x^{2}\right)\right|_{x=4}"#)
        check("pi - 2", #"\pi - 2"#)
        check("x=3/8", #"x = \frac{3}{8}"#)
        check("sin pi / 2", #"\sin\left(\frac{\pi}{2}\right)"#)
        check("tan pi / 4", #"\tan\left(\frac{\pi}{4}\right)"#)
        check("bytes_to_kb 1024", #"1024\,\mathrm{B} \to \mathrm{KiB}"#)
        check("2j^2", #"\left(2\,\mathrm{i}\right)^{2}"#)
        check("ln2^2", #"\left(\ln 2\right)^{2}"#)
        check("to_degrees(pi/2)", #"\frac{\pi}{2}\,\mathrm{rad} \to {}^{\circ}"#)
        check("to_radians(90)", #"90^{\circ} \to \mathrm{rad}"#)
        check("trunc -3.75", #"\operatorname{trunc}\left(-3.75\right)"#)
        check("asinh -2", #"\operatorname{asinh}\left(-2\right)"#)
        check("round -1.25 1", #"\operatorname{round}\left(-1.25, 1\right)"#)
        check("binomial 6 2", #"\binom{6}{2}"#)
        check("mod_power 3 4 5", #"3^{4} \bmod 5"#)
        check("integrate_symbolic 6 2", #"\int 6\,x^{2}\,\mathrm{d}x"#)
        check("integrate_symbolic 1 -1", #"\int 1\,x^{-1}\,\mathrm{d}x"#)
        check("integrate_symbolic 'x^2+1' x", #"\int \left(x^{2} + 1\right)\,\mathrm{d}x"#)
        check("expand '(x+2)^3'", #"\operatorname{expand}\left(\left(x + 2\right)^{3}\right)"#)
        check("limit 3 1e-4 0", #"\lim_{x\to 0} 3\,x^{1 \times 10^{-4}}"#)
        check("cadd 3 4 1 -2", #"\left(3 + 4\,\mathrm{i}\right) + \left(1 - 2\,\mathrm{i}\right)"#)
        check("complex_magnitude 3 -4", #"\left|3 - 4\,\mathrm{i}\right|"#)
        check("area_circle 5", #"\pi \times 5^{2}"#)
        check("pythagorean 3 4", #"\sqrt{3^{2} + 4^{2}}"#)
        check("matrix 2 2 1.00 2 3 4", #"\begin{bmatrix}1.00 & 2 \\ 3 & 4\end{bmatrix}"#)
        check("det 2 2 1 1 2", #"\det\left(\begin{bmatrix}2 & 1 \\ 1 & 2\end{bmatrix}\right)"#)
        check("mmul 1 2 3 4 2 1 1 2", #"\begin{bmatrix}3 & 4\end{bmatrix} \times \begin{bmatrix}1 \\ 2\end{bmatrix}"#)
        check("madd 2 1 3 4 1 2", #"\begin{bmatrix}3 \\ 4\end{bmatrix} + \begin{bmatrix}1 \\ 2\end{bmatrix}"#)
        check("miles_to_kilometers 10.000", #"10.000\,\mathrm{mi} \to \mathrm{km}"#)
        check("kilometers_to_miles(2+3)", #"\left(2 + 3\right)\,\mathrm{km} \to \mathrm{mi}"#)
        check("square_feet_to_square_meters 1", #"1\,\mathrm{ft}^{2} \to \mathrm{m}^{2}"#)
        check("celsius_to_fahrenheit -40", #"-40\,{}^{\circ}\mathrm{C} \to {}^{\circ}\mathrm{F}"#)
        let row = LaTeXEquation(.init(expression: "x=5", answer: "5"))
        XCTAssertEqual(row.source, "x = 5")
        XCTAssertEqual(LaTeXEquation(.init(expression: "7+", answer: nil)).literal, "7+")
    }

    func testWorksheetUnitsAndMatrixSyntaxPreserveInputsAndOmitAnswers() {
        let original = SharedCalculation(expression: "miles_to_kilometers 10.000", answer: "16.09344")
        XCTAssertEqual(LaTeXEquation(original).source, #"10.000\,\mathrm{mi} = 16.09344\,\mathrm{km}"#)
        let question = LaTeXEquation(original, answers: false)
        XCTAssertEqual(question.source, #"10.000\,\mathrm{mi} \to \mathrm{km}"#)
        XCTAssertFalse(question.description.contains("16.09344"))
        let named = SharedCalculation(expression: "complex_add 3 4 1 2", answer: "4 + 6i")
        XCTAssertEqual(LaTeXEquation(named).source,
                       #"\left(3 + 4\,\mathrm{i}\right) + \left(1 + 2\,\mathrm{i}\right) = 4 + 6\,\mathrm{i}"#)
        let single = SharedCalculation(expression: "matrix 1 2 3 4", answer: "[[3,4]]")
        XCTAssertEqual(LaTeXEquation(single).source, #"\begin{bmatrix}3 & 4\end{bmatrix}"#)
        let angle = SharedCalculation(expression: "to_degrees 0", answer: "0")
        XCTAssertEqual(LaTeXEquation(angle).source, #"0\,\mathrm{rad} = 0{}^{\circ}"#)
        let gradient = SharedCalculation(expression: "gradient 'x*y' x y", answer: "['y', 'x']")
        XCTAssertEqual(LaTeXEquation(gradient).source,
                       #"\operatorname{gradient}\left(x \times y, x, y\right) = \left[y, x\right]"#)
        let polar = SharedCalculation(expression: "rect_to_polar 3 4", answer: "Magnitude: 5.0, Phase: 0.9272952180016122 radians")
        XCTAssertEqual(LaTeXEquation(polar).source,
                       #"\operatorname{rect\_to\_polar}\left(3, 4\right) = \left(5.0, 0.9272952180016122\,\mathrm{rad}\right)"#)
        for candidate in [#"['x', '\input{hidden}']"#, "['1', '2', 'file.txt']"] {
            let row = LaTeXEquation(.init(expression: "gradient 'x*y' x y", answer: candidate))
            XCTAssertNotNil(row.literal, "Unsupported arrays stay literal")
        }
        let primitive = SharedCalculation(expression: "integrate_symbolic 6 2", answer: "2*x^3")
        let displayed = LaTeXEquation(primitive)
        XCTAssertEqual(displayed.source, #"\int 6\,x^{2}\,\mathrm{d}x \Rightarrow 2 \times x^{3}"#)
        XCTAssertEqual(displayed.description, "integrate_symbolic 6 2 → 2*x^3")
        XCTAssertEqual(LaTeXEquation(primitive, answers: false).source, #"\int 6\,x^{2}\,\mathrm{d}x"#)
        let factors = SharedCalculation(expression: "prime_factors 84", answer: "{2: 2, 3: 1, 7: 1}")
        XCTAssertEqual(LaTeXEquation(factors).source, #"84 = 2^{2} \times 3 \times 7"#)
        XCTAssertEqual(LaTeXEquation(factors, answers: false).source, #"\operatorname{prime\_factors}\left(84\right)"#)
        let imported = SharedCalculation(expression: "prime_factors 84", answer: #"{2: 2, 3: \input{a}}"#)
        XCTAssertNotNil(LaTeXEquation(imported).literal, "Malformed factors stay literal")
        let stored = SharedCalculation(expression: "mmul $A $B", answer: "[[17],[39]]")
        XCTAssertEqual(LaTeXEquation(stored).source, #"A \times B = \begin{bmatrix}17 \\ 39\end{bmatrix}"#)
        let transpose = SharedCalculation(expression: "transpose [[1,2]]", answer: "[\n  [1],\n  [2]\n]")
        XCTAssertEqual(LaTeXEquation(transpose).source,
                       #"\begin{bmatrix}1 & 2\end{bmatrix}^{\mathrm{T}} = \begin{bmatrix}1 \\ 2\end{bmatrix}"#)
        for draft in ["matrix 2 2 1", "matrix -2 0 4", "det 1 5 4", "run -42",
                      "set a '1+2'", "eval -1", "export_session file.csv"] {
            XCTAssertNotNil(LaTeXEquation(.init(expression: draft)).literal, draft)
        }
    }

    func testEveryCalculationExampleCanBeTypesetWithoutRunningIt() async throws {
        let catalog = OperationRegistry.shared
        let categories: Set<OperationCategory> = [.basicArithmetic, .trigonometry, .advancedMath, .statistics,
            .complexNumbers, .matrix, .calculus, .numberTheory, .combinatorics, .geometry, .constants, .conversions]
        let examples = catalog.sorted.filter { categories.contains($0.category) }.compactMap { catalog.references[$0.name]?.example }
        XCTAssertGreaterThan(examples.count, 230)
        // Use manageable batches even on lower-memory phones.
        for lower in stride(from: 0, to: examples.count, by: 32) {
            let rows = examples[lower...].prefix(32).map { SharedCalculation(expression: $0) }
            let book = try await LaTeXDocument.render(rows: rows, style: .ivory, answers: false)
            XCTAssertEqual(book.equations.count, rows.count)
            XCTAssertEqual(book.equations.compactMap(\.literal), [])
        }
    }

    func testDraftsRemainEditableInBothTheImageAndTeXEditor() async throws {
        // SwiftMath can display these half-entered commands even though a
        // LaTeX editor cannot compile them. Preserve the draft as plain text.
        for raw in [#"\sqrt"#, #"\sqrt[]"#, #"\frac{2}"#, #"\frac1"#, #"\sum^\frac"#,
                    #"\int^0_1^2"#, #"\frac{a^b^c}{d}"#, #"n_{2}_{3}"#, #"$x^2^3$"#,
                    #"\pi_ 1 _ 2"#, #"\text{value_i}"#, #"\text{x^2}"#, #"\hat"#,
                    #"\left(\frac12"#, #"\begin{matrix}x^\end{matrix}"#] {
            XCTAssertNotNil(LaTeXEquation(.init(expression: raw)).literal, raw)
        }
        let cases = [
            (#"f'(x)=\frac{1}{x}"#, #"f^{\prime}(x)=\frac{1}{x}"#),
            ("f′(t)", #"f^{\prime}(t)"#),
            ("y″(x)", #"y^{\prime\prime}(x)"#),
            ("f’’(x)", #"f^{\prime\prime}(x)"#),
            (#"x_{n+1}=x_n-\frac{f(x_n)}{f'(x_n)}"#, #"x_{n+1}=x_n-\frac{f(x_n)}{f^{\prime}(x_n)}"#)
        ]
        for (raw, expected) in cases {
            let equation = LaTeXEquation(.init(expression: raw))
            XCTAssertEqual(equation.source, expected)
            XCTAssertEqual(equation.description, raw)
        }
        let formulas = cases.map { $0.0 } + [
            #"\sum_{k=0}^n\binom{n}{k}=2^n"#, #"\int_0^\pi \sin(x)\,dx=2"#, #"\sqrt[3]{8}=2"#,
            #"\frac12 + \frac{1}2 = 1"#, #"\text{Area}=\pi r^2"#,
            #"\begin{aligned}a_1&=b^2\\a_2&=c^3\end{aligned}"#, #"\left. x^3 \right|_0^1=1"#
        ]
        let document = try await LaTeXDocument.render(rows: formulas.map { SharedCalculation(expression: $0) },
                                                      style: .ivory, answers: true)
        XCTAssertEqual(document.equations.compactMap(\.literal), [String]())
    }

    func testLaTeXRecognizesMathOnlyAndNeverRunsNotebookOrTeXCommands() {
        let draft = #"\[\int_0^\pi \sin(x)\,dx\]"#
        let row = LaTeXEquation(.init(expression: draft))
        XCTAssertEqual(row.source, #"\int_0^\pi \sin(x)\,dx"#)
        XCTAssertNil(row.literal)
        let marked = LaTeXEquation(.init(expression: "\\\u{0301}%\u{0301}{\u{0301}a}"))
        XCTAssertNotNil(marked.literal)
        // Each accent joins the preceding punctuation into one grapheme.
        // Compare the full exported bytes, including each escape and accent.
        let expected = "\\text{\\textbackslash{}\u{0301}\\%\u{0301}\\{\u{0301}a\\}}"
        XCTAssertEqual(Array(marked.source.utf8), Array(expected.utf8))
        let privateText = "omitted-answer"
        for raw in [#"\int_0^"#, #"\sin{x_}"#, #"\begin{itemize}x\end{itemize}"#,
                    #"\begin{bmatrix}1&2\end{pmatrix}"#, #"\begin{matrix}1&\input{file}\end{matrix}"#,
                    #"\begin{aligned}x&=4"#, #"\frac{x}{\begin{gathered}x}\end{gathered}"#,
                    #"\input{private}"#, #"\sqrt{\write18{bad}}"#, #"\frac{1}{2}%\end{document}"#,
                    #"\def\X{foo}"#, #"\frac{1}{2}^^5cinput"#, "save_data 'private/file'",
                    String(repeating: "{", count: 100) + "x" + String(repeating: "}", count: 100)] {
            let draft = LaTeXEquation(.init(expression: raw))
            XCTAssertNotNil(draft.literal, raw)
            let item = LaTeXEquation(.init(expression: raw, answer: privateText), answers: false)
            XCTAssertNotNil(item.literal)
            XCTAssertFalse(item.source.contains(privateText))
            XCTAssertFalse(item.source.contains(#"\input"#))
            XCTAssertFalse(item.source.contains(#"\write"#))
            XCTAssertFalse(item.source.contains(#"\def"#))
            XCTAssertFalse(item.source.contains(#"\end{document}"#))
            XCTAssertFalse(item.source.contains("^^"))
        }
    }

    func testGraphTeXKeepsBothAxesWithoutRepeatingSuppliedLabels() {
        let orbit = CurveSpec(expression: "x(t) = cos(t)", mode: .parametric, secondary: "sin(t)")
        XCTAssertEqual(orbit.equations, ["x(t) = cos(t)", "y(t) = sin(t)"])
        let rows = orbit.equations.map { LaTeXEquation(.init(expression: $0)) }
        XCTAssertEqual(rows.map(\.source), [#"x\left(t\right) = \cos\left(t\right)"#,
                                           #"y\left(t\right) = \sin\left(t\right)"#])
        XCTAssertEqual(CurveSpec(expression: "sin(x)").equations, ["y = sin(x)"])
        let polar = CurveSpec(expression: "cos(3*theta)", mode: .polar)
        XCTAssertEqual(LaTeXEquation(.init(expression: polar.equations[0])).source,
                       #"r = \cos\left(3 \times \theta\right)"#)
    }

    func testLaTeXPagesUseTheSameMathInPreviewImagePDFAndSource() async throws {
        let rows = (1...18).map { SharedCalculation(expression: "(1+sqrt(\($0)))/2", answer: "omitted-answer") }
        for style in LaTeXStyle.allCases {
            let book = try await LaTeXDocument.render(rows: rows, style: style, answers: false)
            XCTAssertGreaterThan(book.pages.count, 1)
            XCTAssertEqual(book.pages.flatMap(\.descriptions).count, rows.count)
            XCTAssertEqual(book.equations.count, rows.count)
            XCTAssertFalse(book.source.contains("omitted-answer"))
            XCTAssertTrue(book.source.contains(#"\frac{1 + \sqrt{18}}{2}"#))
            XCTAssertTrue(book.texFile.contains(#"\begin{document}"#))
            XCTAssertFalse(book.texFile.contains("omitted-answer"))
            let provider = try XCTUnwrap(CGDataProvider(data: book.pdf as CFData))
            XCTAssertEqual(CGPDFDocument(provider)?.numberOfPages, book.pages.count)
            XCTAssertEqual(book.fallbackCount, 0)
            let image = try book.image(page: 0)
            XCTAssertGreaterThanOrEqual(image.width, 1500)
            XCTAssertThrowsError(try book.image(page: book.pages.count))
            XCTAssertFalse(try PaperImage(image: image).png().isEmpty)
            if #available(iOS 18.2, *) {
                let pdf = try await EquationPDF(data: book.pdf).exported(as: .pdf)
                let type = UTType(filenameExtension: "tex", conformingTo: .text) ?? .plainText
                let source = try await EquationFile(source: book.texFile).exported(as: type)
                XCTAssertEqual(pdf, book.pdf)
                XCTAssertEqual(source, Data(book.texFile.utf8))
            }
        }
        let plain = try await LaTeXDocument.render(rows: [.init(expression: "x +"), .init(expression: "sqrt(16)", answer: "4")],
                                                  style: .ivory, answers: true)
        XCTAssertEqual(plain.fallbackCount, 1)
        XCTAssertTrue(plain.source.contains(#"\sqrt{16} = 4"#))
        XCTAssertTrue(plain.pages[0].descriptions.joined().contains("x +"))
    }

    func testTheFractionBarIsPresentInTheActualTransparentImage() async throws {
        // Glyphs are Core Text, rules are Bezier paths. A missing drawing
        // context can leave the digits intact but erase the division bar.
        let document = try await LaTeXDocument.render(rows: [.init(expression: "11111 / 22222")],
                                                      style: .clear, answers: true)
        let image = try document.image(page: 0)
        let width = image.width, height = image.height
        let crop = document.pages[0]
        XCTAssertLessThan(crop.width, 320, "An isolated formula should crop to its content")
        XCTAssertEqual(max(width, height), 2048, "Tight crops should remain sharp at presentation size")
        XCTAssertEqual(CGFloat(width) / CGFloat(height), crop.width / crop.height, accuracy: 0.002)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        let hasBar = (0..<height).contains { y in
            (width/5..<(width * 4/5)).allSatisfy { x in bytes[y * width + x] < 80 }
        }
        XCTAssertTrue(hasBar)
        let rgba = try XCTUnwrap(image.dataProvider?.data)
        let data = try XCTUnwrap(CFDataGetBytePtr(rgba))
        XCTAssertTrue((0..<4).allSatisfy { data[$0] == 0 }, "Clear must preserve the transparent edge")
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
