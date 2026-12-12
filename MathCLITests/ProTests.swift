import StoreKit
import StoreKitTest
import UIKit
import SwiftUI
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

    func testGuidedInputRulesNeverRestrictPersonalFormulas() throws {
        let invalid: [(RecipePack, Int, [String: String])] = [
            (.essentials, 0, ["original": "0"]), (.essentials, 1, ["total": "0"]),
            (.essentials, 2, ["people": "0"]), (.essentials, 2, ["people": "2.5"]),
            (.geometry, 0, ["height": "-3"]), (.geometry, 1, ["radius": "-2"]),
            (.analysis, 0, ["weight_a": "0", "weight_b": "0"]), (.analysis, 1, ["deviation": "-1"]),
            (.analysis, 2, ["x2": "2"]), (.motion, 0, ["time": "0"]), (.motion, 2, ["mass": "-3"])
        ]
        for (pack, index, edits) in invalid {
            let card = pack.cards[index]
            let fields = card.example().merging(edits) { _, new in new }
            XCTAssertThrowsError(try card.equation(fields), card.name)
        }
        let personal = Recipe("Signed", "{time} + {radius}")
        XCTAssertEqual(try personal.equation(["time": "-2", "radius": "−2,5"]), "(-2) + (-2.5)")
        let acceleration = RecipePack.motion.cards[1]
        XCTAssertEqual(acceleration.fieldTitle("final_velocity"), "Final Velocity (m/s)")
        XCTAssertNoThrow(try acceleration.equation(["final_velocity": "-4", "initial_velocity": "1", "time": "2"]))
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
        let listener = Task { await store.listen() }
        defer { listener.cancel() }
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

        // Drive StoreKit through the same sheet API used by the app. Looking
        // up the latest transaction immediately after a synthetic purchase
        // can race propagation from the test store to Transaction.latest.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var id: UInt64?
        await store.purchase { offer in
            let result = try await offer.purchase(confirmIn: scene)
            if case let .success(.verified(transaction)) = result {
                XCTAssertEqual(transaction.environment, .xcode)
                id = transaction.id
            }
            return result
        }
        let transactionID = try XCTUnwrap(id, store.message ?? "Missing verified local transaction")
        XCTAssertTrue(store.access.pro)
        let reopened = ProStore()
        try await waitForEntitlement(true, in: reopened)
        let restored = ProStore()
        await restored.restore()
        XCTAssertTrue(restored.access.pro, restored.message ?? "Entitlement was not restored")
        if restored.access.pro {
            // Verify the paid catalog under a real local entitlement. The
            // production store never exposes a way to toggle Pro for tests.
            let size = CGSize(width: 390, height: 792)
            let theme = restored.access.effectiveTheme(.iris)
            XCTAssertEqual(theme, .iris)
            XCTAssertTrue(restored.access.allows(.motion))
            let finish = theme.palette(.light)
            let packs = NavigationStack { RecipesView().navigationTitle("Recipes") }
                .environment(restored)
                .environment(\.palette, finish)
                .environment(\.colorScheme, .light)
                .environment(\.horizontalSizeClass, .compact)
                .tint(finish.tint)
                .frame(width: size.width, height: size.height)
            try await attachLayout(packs, size: size, name: "30-pro")
        }
        try session.refundTransaction(identifier: UInt(transactionID))
        try await waitForEntitlement(false, in: reopened)
    }

    private func waitForEntitlement(_ entitled: Bool, in store: ProStore) async throws {
        for _ in 0..<60 {
            await store.refresh()
            if store.access.pro == entitled { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(store.access.pro, entitled, "Local StoreKit entitlement did not update")
    }
}
