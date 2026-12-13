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

    func testDictatedArithmeticAnglesUnitsAndListsUseCalculatorOperations() throws {
        let examples = [
            ("What's three plus five?", "8"), ("What’s 15 x 8?", "120"),
            ("25 percent of 160", "40"), ("12.5% of 80", "10"),
            ("Square root of 144", "12"), ("cube root of negative eight", "-2"),
            ("sine of 30 degrees", "0.5"), ("cos 60°", "0.5"),
            ("mean of 2, 4 and 9", "5"), ("average of two and four", "3"),
            ("convert 32 degrees Fahrenheit to Celsius", "0"), ("0 °C to °F", "32"),
            ("10 minus negative two", "12"), ("17 % 5", "2"),
        ]
        for (spoken, expected) in examples {
            XCTAssertEqual(try? QuickMath.answer(spoken), expected)
        }
        for text in ["calculate run payroll", "mean of 1, 2 and ans", "sine of 30 feet",
                     "25 percent of", "what is 3 plus 5 | persist secret?", "convert 1 kg to minutes"] {
            XCTAssertThrowsError(try QuickMath.answer(text))
        }
    }

    func testSpotlightHasPublicMetadataAndStrictRoundTripsOnly() throws {
        let cards = MathDiscovery.cards
        XCTAssertEqual(cards.count, OperationRegistry.shared.count + 2)
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        for card in cards {
            XCTAssertEqual(MathDiscovery.destination(for: card.id), card.destination)
            XCTAssertFalse(card.title.isEmpty)
            XCTAssertFalse(card.summary.isEmpty)
            XCTAssertTrue(card.keywords.contains("Math CLI"))
        }
        XCTAssertTrue(try QuickMath.reference("√").contains("sqrt"))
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
