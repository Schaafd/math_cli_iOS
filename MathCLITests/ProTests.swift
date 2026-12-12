import StoreKit
import StoreKitTest
import XCTest
@testable import MathCLI

@MainActor
final class ProTests: XCTestCase {
    func testAccessPolicyAndSavedWorkAfterRevocation() throws {
        let free = FeatureAccess(pro: false), pro = FeatureAccess(pro: true)
        let suite = "MathCLI.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = RecipeBook(defaults: defaults)
        XCTAssertEqual(MathCLITheme.allCases.filter { free.allows($0) }.count, 8)
        XCTAssertEqual(free.effectiveTheme(.iris), .default)
        XCTAssertEqual(pro.effectiveTheme(.iris), .iris)
        XCTAssertTrue(free.allows(.essentials))
        XCTAssertFalse(free.allows(.geometry))
        for i in 1...FeatureAccess.includedRecipes {
            try book.save(Recipe("Test \(i)", "{x} + \(i)"), access: free)
        }
        var fourth = Recipe("Fourth", "{x} * {x}")
        XCTAssertThrowsError(try book.save(fourth, access: free))
        try book.save(fourth, access: pro)
        let reopened = RecipeBook(defaults: defaults)
        XCTAssertEqual(reopened.items.count, 4)
        fourth.name = "Still mine"
        try reopened.save(fourth, access: free)
        XCTAssertEqual(reopened.items.last?.name, "Still mine")
        XCTAssertThrowsError(try reopened.save(Recipe("Another", "2 + 2"), access: free))
        XCTAssertEqual(try fourth.equation(["x": "-2"]), "(-2) * (-2)")
        XCTAssertThrowsError(try fourth.equation(["x": "2 | clear_vars"]))
        XCTAssertThrowsError(try Recipe("Broken", "3 + {width").readyToSave())
    }

    func testAllGuidedExamplesUseTheSameFreeMathEngine() throws {
        let engine = OperationExecutor()
        let answers: [RecipePack: [Double]] = [
            .essentials: [50, 25, 21],
            .geometry: [5, 25 * .pi, 32 * .pi, 5],
            .analysis: [89.2, 2, 8],
            .motion: [60, 4, 80]
        ]
        for pack in RecipePack.allCases {
            let cards = pack.cards
            let expected = try XCTUnwrap(answers[pack])
            XCTAssertEqual(cards.count, expected.count)
            for (card, answer) in zip(cards, expected) {
                try card.readyToSave()
                let command = try card.equation(card.example())
                XCTAssertEqual(try XCTUnwrap(engine.preview(command)?.scalar), answer, accuracy: 1e-10, card.name)
            }
        }
    }

    /// SKTestSession uses only the local fixture copied to this test bundle.
    /// No purchase sheet, Apple Account, App Store Connect or live payment.
    func testLocalStorePurchaseRelaunchAndRefund() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "MathCLI", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions(); session.resetToDefaultState() }

        let store = ProStore()
        await store.refresh()
        XCTAssertFalse(store.access.pro)
        for _ in 0..<12 {
            await store.loadProduct()
            if store.product != nil { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let product = try XCTUnwrap(store.product, store.message ?? "Missing test product")
        XCTAssertEqual(product.id, ProStore.productID)
        XCTAssertEqual(store.product?.type, .nonConsumable)
        XCTAssertFalse(store.product?.displayPrice.isEmpty ?? true)
        await store.purchase { _ in .userCancelled }
        XCTAssertFalse(store.access.pro)
        XCTAssertNil(store.message)
        await store.purchase { _ in .pending }
        XCTAssertFalse(store.access.pro)
        XCTAssertNotNil(store.message)

        let transaction = try await session.buyProduct(identifier: ProStore.productID, options: [])
        var result: VerificationResult<StoreKit.Transaction>?
        for _ in 0..<30 {
            result = await StoreKit.Transaction.latest(for: ProStore.productID)
            if result != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let purchase = try XCTUnwrap(result)
        await store.purchase { _ in .success(purchase) }
        XCTAssertTrue(store.access.pro)
        let reopened = ProStore()
        await reopened.refresh()
        XCTAssertTrue(reopened.access.pro)
        let restored = ProStore()
        await restored.restore()
        XCTAssertTrue(restored.access.pro, restored.message ?? "Entitlement was not restored")
        try session.refundTransaction(identifier: UInt(transaction.id))
        for _ in 0..<20 {
            await reopened.refresh()
            if !reopened.access.pro { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(reopened.access.pro)
    }
}
