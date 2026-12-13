import AppIntents
import XCTest
@testable import MathCLI

@MainActor
final class IntentTests: XCTestCase {
    func testActionsReturnTextForSiriAndOtherApps() async throws {
        XCTAssertEqual(MathAppShortcuts.appShortcuts.count, 5)
        let calculate = CalculateWithMath()
        calculate.expression = "sqrt(144) + 3^2"
        let value = try await calculate.perform()
        XCTAssertEqual(value.value, "21")
        let format = TypesetEquation()
        format.equation = "pi * x^2"
        let equation = try await format.perform()
        XCTAssertEqual(equation.value, "π × x²")
        let lookup = LookUpMathCommand()
        lookup.query = "mean"
        let reference = try await lookup.perform()
        XCTAssertTrue(try XCTUnwrap(reference.value).contains("mean 2 4 4 6 9"))
    }
}
