import StoreKit
import StoreKitTest
import UIKit
import SwiftUI
import SwiftData
import XCTest
@testable import MathCLI

@MainActor
final class ProTests: XCTestCase {
    // The app's StorageRoot owns its store throughout rendering. Keep this
    // in-memory store alive until the hosted graph and its tasks are done.
    private var retainedContainer: ModelContainer?

    func testTrialAccessUsesOriginalPurchaseAndStopsAtExactly168Hours() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(604_800)
        XCTAssertEqual(ProPlan.resolve(paid: false, trial: nil, now: start), .free)
        XCTAssertEqual(ProPlan.resolve(paid: false, trial: start, now: start), .trial(until: end))
        XCTAssertTrue(ProPlan.resolve(paid: false, trial: start, now: end.addingTimeInterval(-1)).unlocksPro)
        XCTAssertEqual(ProPlan.resolve(paid: false, trial: start, now: end), .expired)
        XCTAssertFalse(ProPlan.resolve(paid: false, trial: start, now: start.addingTimeInterval(-10)).unlocksPro)
        XCTAssertEqual(ProPlan.resolve(paid: true, trial: start, now: end), .lifetime)
        XCTAssertFalse(ProPlan.resolve(paid: false, trial: nil, now: start, revoked: true).unlocksPro)
        XCTAssertEqual(ProPlan.resolve(paid: false, trial: start, now: start, revoked: true), .expired)
    }

    func testFreeTrialIsSeparateRestorableAndCannotBecomeLifetimeAccess() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "MathCLI", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions(); session.resetToDefaultState() }
        let store = ProStore()
        await store.refresh()
        for _ in 0..<15 {
            await store.loadProduct()
            if store.trialProduct != nil && store.product != nil { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let trial = try XCTUnwrap(store.trialProduct)
        XCTAssertEqual(trial.displayName, "7-day Trial")
        XCTAssertEqual(store.product?.displayName, "Math Zen Pro")
        XCTAssertEqual(trial.id, ProStore.trialID)
        XCTAssertEqual(trial.type, .nonConsumable)
        XCTAssertEqual(trial.price, 0)
        XCTAssertGreaterThan(try XCTUnwrap(store.product?.price), 0)
        try await captureTrialScreen(store, name: "50-trial-offer")
        await store.startTrial { _ in .userCancelled }
        XCTAssertEqual(store.plan, .free)
        await store.startTrial { _ in .pending }
        XCTAssertFalse(store.access.pro)
        let record = try await session.buyProduct(identifier: trial.id, options: [])
        let result = try await verifiedPurchase(record.id, paid: false)
        let transaction = try result.payloadValue
        let end = transaction.originalPurchaseDate.addingTimeInterval(604_800)
        await store.startTrial { product in
            XCTAssertEqual(product.id, ProStore.trialID)
            return .success(result)
        }
        XCTAssertEqual(store.plan, .trial(until: end))
        XCTAssertFalse(store.canStartTrial)
        let restored = ProStore()
        await restored.restore()
        XCTAssertEqual(restored.plan, .trial(until: end))
        XCTAssertTrue(restored.access.pro)
        XCTAssertTrue(restored.access.allows(.geometry))
        XCTAssertTrue(restored.access.mayAddRecipe(currentCount: 5))
        await restored.loadProduct()
        try await captureTrialScreen(restored, name: "51-trial-active")
        try await captureTrialGraph(restored)
        await restored.startTrial { _ in XCTFail("Cannot restart an active trial"); return .userCancelled }
        let paid = try await session.buyProduct(identifier: ProStore.productID, options: [])
        let verification = try await verifiedPurchase(paid.id)
        await restored.loadProduct()
        await restored.purchase { _ in .success(verification) }
        XCTAssertEqual(restored.plan, .lifetime)
        try session.refundTransaction(identifier: UInt(paid.id))
        for _ in 0..<80 {
            await restored.refresh()
            if restored.plan != .lifetime { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(restored.plan, .trial(until: end))
        try session.refundTransaction(identifier: UInt(record.id))
        try await waitForEntitlement(false, in: restored)
        XCTAssertFalse(restored.access.pro)
    }

    private func captureTrialGraph(_ store: ProStore) async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: configuration)
        retainedContainer = container
        let model = CalculatorViewModel(sessions: SessionManager(modelContext: container.mainContext))
        let notebook = try XCTUnwrap(model.sessions.currentSession)
        var draft = GraphDraft(curves: [])
        let orbit = CurveSpec(expression: "3*cos(t)", mode: .parametric, secondary: "3*sin(t)", color: 1)
        let rose = CurveSpec(expression: "3*cos(5θ)", mode: .polar, color: 0)
        XCTAssertTrue(draft.upsert(orbit, pro: store.access.pro))
        XCTAssertTrue(draft.upsert(rose, pro: store.access.pro))
        let size = CGSize(width: 390, height: 844)
        draft.applyBounds(GraphWindow(xMin: -3.6, xMax: 3.6, yMin: -3.6, yMax: 3.6), aspect: 1)
        notebook.graphDraft = try JSONEncoder().encode(draft)
        let finish = MathCLITheme.default.palette(.light)
        let graph = GraphWorkspace(session: notebook)
            .modelContainer(container)
            .environment(model).environment(model.sessions).environment(store)
            .environment(\.palette, finish)
            .environment(\.colorScheme, .light)
            .environment(\.horizontalSizeClass, .compact)
            .frame(width: size.width, height: size.height)
        try await attachLayout(graph, size: size, name: "60-rose-and-orbit", scale: 3) { image in
            guard let frame = image.cgImage else { return false }
            return Self.hasBothCurves(frame)
        }
        let saved = try XCTUnwrap(GraphDraft.decode(try XCTUnwrap(notebook.graphDraft)))
        XCTAssertEqual(saved.curves, draft.curves)
        XCTAssertEqual(saved.selected, draft.selected)
        XCTAssertEqual(saved.equalAxes, true)
    }

    /// Check the rendered graph, not the equation badges or the sampler's
    /// input. Only the two curves have mint and orange ink inside the plot.
    private static func hasBothCurves(_ frame: CGImage) -> Bool {
        let width = 390, height = 844
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                        CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        var rose = 0, orbit = 0
        for offset in stride(from: 100 * width * 4, to: 430 * width * 4, by: 4) {
            let red = bytes[offset], green = bytes[offset + 1], blue = bytes[offset + 2]
            if red < 155 && green > 188 && blue > 165 { rose += 1 }
            if red > 194 && green > 120 && green < 212 && blue < 138 { orbit += 1 }
        }
        return rose > 160 && orbit > 160
    }

    private func captureTrialScreen(_ store: ProStore, name: String) async throws {
        let size = CGSize(width: 390, height: 844)
        let finish = MathCLITheme.default.palette(.light)
        let view = NavigationStack { UpgradeView(welcome: true).navigationBarTitleDisplayMode(.inline) }
            .environment(store)
            .environment(\.palette, finish)
            .environment(\.colorScheme, .light)
            .tint(finish.tint)
            .frame(width: size.width, height: size.height)
        try await attachLayout(view, size: size, name: name, scale: 3)
    }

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
                let inputs = try card.prepare(card.example())
                XCTAssertNotNil(card.sketch(inputs.numbers, answer: answer))
                let command = inputs.expression
                XCTAssertEqual(try XCTUnwrap(engine.preview(command)?.scalar), answer, accuracy: 1e-10, card.name)
            }
        }
    }

    func testIllustrationsReflectTheNumbersWithoutRoundingTheAnswer() throws {
        let split = RecipePack.essentials.cards[2]
        for n in [1, 4, 5, 19, 100_000] {
            let inputs = try split.prepare(["total": "84", "people": String(n)])
            let result = try XCTUnwrap(OperationExecutor().preview(inputs.expression)?.scalar)
            XCTAssertEqual(result, 84 / Double(n), accuracy: 1e-12)
            XCTAssertEqual(split.sketch(inputs.numbers, answer: result),
                           .portion(1 / Double(n), divisions: n <= 16 ? n : 0))
        }
        let triangle = RecipePack.geometry.cards[0]
        let inputs = try triangle.prepare(["base": "4", "height": "3"])
        XCTAssertEqual(triangle.sketch(inputs.numbers, answer: 5), .triangle(4, 3))
        XCTAssertNil(Recipe("Groups", "{people}").sketch(["people": 4], answer: 4))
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

        // buyProduct is the headless StoreKitTest API. Do not try to
        // present a purchase sheet on XCTest's background host window.
        // Require an independently verified entitlement for this specific
        // test transaction, even if the store takes a while to publish it.
        print("Local store: buying the fixture")
        let transaction = try await session.buyProduct(identifier: product.id, options: [])
        XCTAssertEqual(transaction.environment, .xcode)
        XCTAssertEqual(transaction.productID, product.id)
        print("Local store: waiting for the verified transaction")
        let verification = try await verifiedPurchase(transaction.id)
        await store.purchase { _ in .success(verification) }
        XCTAssertTrue(store.access.pro)
        let reopened = ProStore()
        try await waitForEntitlement(true, in: reopened)
        print("Local store: restoring the purchase")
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
            let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
            let container = try ModelContainer(for: Session.self, HistoryEntry.self, configurations: configuration)
            let model = CalculatorViewModel(sessions: SessionManager(modelContext: container.mainContext))
            for (pack, card, name) in [(RecipePack.geometry, 0, "37-triangle"),
                                       (.analysis, 1, "38-zscore")] {
                let form = NavigationStack { RecipeForm(recipe: pack.cards[card], pack: pack) }
                    .environment(model)
                    .environment(restored)
                    .environment(\.palette, finish)
                    .environment(\.colorScheme, .light)
                    .environment(\.horizontalSizeClass, .compact)
                    .tint(finish.tint)
                    .frame(width: size.width, height: size.height)
                try await attachLayout(form, size: size, name: name)
            }
        }
        print("Local store: issuing a refund")
        try session.refundTransaction(identifier: UInt(transaction.id))
        try await waitForEntitlement(false, in: reopened)
        XCTAssertFalse(reopened.access.pro)
    }

    private func verifiedPurchase(_ id: UInt64, paid: Bool = true) async throws -> VerificationResult<StoreKit.Transaction> {
        for attempt in 0..<150 {
            for await result in StoreKit.Transaction.currentEntitlements {
                guard case let .verified(transaction) = result, transaction.id == id else { continue }
                XCTAssertEqual(ProStore.grantsAccess(transaction), paid)
                return result
            }
            if attempt == 25 {
                // Some runtimes cache the empty entitlement query from
                // before buyProduct. Request the same sync as Restore.
                print("Local store: requesting a receipt sync")
                try await AppStore.sync()
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw StoreFixtureError.missingVerifiedTransaction
    }

    private enum StoreFixtureError: Error {
        case missingVerifiedTransaction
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
