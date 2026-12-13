import XCTest
@testable import MathCLI

@MainActor
final class DiscoveryTests: XCTestCase {
    func testQuickCalculationsAreIsolatedFromNotebooksAndCannotRunScripts() throws {
        let engine = OperationExecutor()
        let prior = engine.lastResult.description
        XCTAssertEqual(try QuickMath.answer("sqrt(144) + 3^2"), "21")
        XCTAssertEqual(try QuickMath.answer("mean 2 4 9"), "5")
        XCTAssertEqual(try QuickMath.answer("15 times 8 divided by 3"), "40")
        XCTAssertEqual(try QuickMath.answer("add 3 4 | multiply 2"), "14")
        for text in ["ans", "$ans", "set hidden 8", "a = 99", "run foo", "load_data x",
                     "persist v 1", "def cos x = 0", "2 | export_session x", "1/0",
                     String(repeating: "2+", count: 200) + "3"] {
            XCTAssertThrowsError(try QuickMath.answer(text))
        }
        XCTAssertEqual(engine.lastResult.description, prior)
        XCTAssertTrue(try QuickMath.reference("mean").contains("mean"))
        XCTAssertThrowsError(try QuickMath.reference("not_a_command_zzz"))
    }

    func testSpotlightHasPublicMetadataAndStrictRoundTripsOnly() throws {
        let cards = MathDiscovery.cards
        XCTAssertEqual(cards.count, OperationRegistry.shared.count + 2)
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        for card in cards {
            XCTAssertEqual(MathDiscovery.destination(for: card.id), card.destination)
            XCTAssertFalse(card.title.isEmpty)
            XCTAssertFalse(card.summary.isEmpty)
        }
        for invalid in ["", "com.example.fake", MathDiscovery.prefix + "command.unknown",
                        MathDiscovery.prefix + "command.add | clear_vars", MathDiscovery.prefix + "graph/../../"] {
            XCTAssertNil(MathDiscovery.destination(for: invalid))
        }
        XCTAssertEqual(MathDiscovery.destination(for: MathDiscovery.prefix + "command.mean"), .library("mean"))
    }

    func testRepeatedShortcutLaunchesAndColdStartQueue() {
        let router = CalculationRouter()
        router.open(.graph)
        let first = router.pending
        router.open(.graph)
        XCTAssertNotEqual(first?.id, router.pending?.id)
        XCTAssertNil(router.take(first))
        XCTAssertEqual(router.take(router.pending), .graph)
        XCTAssertNil(router.pending)
    }
}
