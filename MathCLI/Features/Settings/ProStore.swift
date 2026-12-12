import Foundation
import Observation
import StoreKit

/// A purchase unlocks convenience tools. Evaluation, notebooks, the terminal
/// format, bookmarks, custom functions and all existing themes remain free.
struct FeatureAccess: Equatable {
    static let includedRecipes = 3
    let pro: Bool

    func mayAddRecipe(currentCount: Int) -> Bool { pro || currentCount < Self.includedRecipes }
    func allows(_ theme: MathCLITheme) -> Bool { pro || !theme.requiresPro }
    func effectiveTheme(_ candidate: MathCLITheme) -> MathCLITheme { allows(candidate) ? candidate : .default }
    func allows(_ pack: RecipePack) -> Bool { pack == .essentials || pro }
}

@MainActor
@Observable
final class ProStore {
    static let productID = "com.codingzen.MathCLI.pro"
    private(set) var access = FeatureAccess(pro: false)
    private(set) var product: Product?
    private(set) var busy = false
    private(set) var loading = false
    private(set) var message: String?
    private var revision = 0

    static func grantsAccess(_ transaction: StoreKit.Transaction) -> Bool {
        transaction.productID == productID && transaction.productType == .nonConsumable &&
            transaction.revocationDate == nil && !transaction.isUpgraded
    }

    /// Recompute on launch, foreground, purchase, refunds and changes on
    /// another device. A preference or imported backup never grants access.
    func refresh() async {
        revision &+= 1
        let reading = revision
        var entitled = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.grantsAccess(transaction) {
                entitled = true
                break
            }
        }
        guard reading == revision, !Task.isCancelled else { return }
        access = FeatureAccess(pro: entitled)
        if entitled { message = nil }
    }

    func listen() async {
        for await update in StoreKit.Transaction.updates {
            if Task.isCancelled { return }
            guard case .verified(let transaction) = update, transaction.productID == Self.productID else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func loadProduct() async {
        guard !access.pro, !loading, product == nil else { return }
        loading = true
        defer { loading = false }
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first { $0.id == Self.productID && $0.type == .nonConsumable }
            message = product == nil ? "Pro isn’t available in the App Store right now. Free features are ready to use." : nil
        } catch {
            if !Task.isCancelled { message = "Couldn’t load the price. Check your connection and try again." }
        }
    }

    func purchase(using buy: (Product) async throws -> Product.PurchaseResult) async {
        guard !busy, !access.pro, let product else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await buy(product) {
            case .success(.verified(let transaction)) where Self.grantsAccess(transaction):
                revision &+= 1
                access = FeatureAccess(pro: true)
                await transaction.finish()
            case .success:
                message = "The App Store couldn’t verify this purchase. Try Restore Purchases."
            case .pending:
                message = "Waiting for approval. Pro will unlock when Apple confirms the purchase."
            case .userCancelled: break
            @unknown default:
                message = "The purchase is incomplete. Try Restore Purchases before buying again."
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = "The purchase couldn’t finish. Please try again or restore a previous purchase."
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !access.pro { message = "No Pro purchase was found for this Apple Account." }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = "Couldn’t restore purchases. Check your Apple Account and connection."
        }
    }
}
