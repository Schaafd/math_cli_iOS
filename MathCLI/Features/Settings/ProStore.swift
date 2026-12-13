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

/// A zero-price non-consumable records one original start per Apple Account.
/// Restoring, reinstalling, and switching devices never grant a fresh week.
enum ProPlan: Equatable {
    case free, trial(until: Date), expired, lifetime

    static func resolve(paid: Bool, trial: Date?, now: Date, revoked: Bool = false) -> Self {
        if paid { return .lifetime }
        if revoked { return .expired }
        guard let start = trial else { return .free }
        let end = start.addingTimeInterval(7 * 24 * 60 * 60)
        guard start <= now && now < end else { return .expired }
        return .trial(until: end)
    }

    var unlocksPro: Bool {
        switch self {
        case .trial, .lifetime: true
        case .free, .expired: false
        }
    }
}

@MainActor
@Observable
final class ProStore {
    static let productID = "com.codingzen.MathCLI.pro"
    static let trialID = "com.codingzen.MathCLI.pro.trial7"
    private(set) var product: Product?
    private(set) var trialProduct: Product?
    private(set) var busy = false
    private(set) var loading = false
    private(set) var checked = false
    private(set) var message: String?
    private var revision = 0
    private var paid = false
    private var trialStart: Date?
    private var trialRevoked = false
    private var signedThrough = Date.distantPast
    private var tick = Date.distantPast

    /// Recheck the wall clock both when rendering and at the point of use.
    /// A signed date is a lower bound even if the device clock is moved back.
    var plan: ProPlan {
        let now = Date()
        return .resolve(paid: paid, trial: trialStart, now: now < (trialStart ?? .distantPast)
                        ? now : max(now, signedThrough, tick), revoked: trialRevoked)
    }

    var access: FeatureAccess { FeatureAccess(pro: plan.unlocksPro) }
    var statusLine: String {
        switch plan {
        case .free: "Compare Free and Pro"
        case .expired: "Trial ended · See lifetime access"
        case .trial(let end): "Trial ends " + end.formatted(date: .abbreviated, time: .shortened)
        case .lifetime: "Lifetime access"
        }
    }
    var canStartTrial: Bool { checked && plan == .free && trialProduct != nil && product != nil }
    var endDate: Date? {
        if case .trial(let end) = plan { return end }
        return nil
    }

    /// Active views also update at the boundary without a relaunch. Sleep
    /// in short stretches so system time corrections are observed promptly.
    func watchExpiry() async {
        while let end = endDate, !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(min(60, max(0, end.timeIntervalSinceNow)))) }
            catch { return }
            guard !Task.isCancelled else { return }
            tick = max(tick, Date())
        }
    }

    private static func matches(_ transaction: StoreKit.Transaction, _ id: String) -> Bool {
        transaction.productID == id && transaction.productType == .nonConsumable &&
            transaction.revocationDate == nil && !transaction.isUpgraded
    }

    static func grantsAccess(_ transaction: StoreKit.Transaction) -> Bool {
        matches(transaction, productID)
    }

    /// Read both grants. Finding the trial first must not obscure a permanent
    /// purchase. A preference, synced notebook or unverified receipt grants nothing.
    func refresh() async {
        revision &+= 1
        let reading = revision
        var entitled = false
        var start: Date?
        var signed = Date.distantPast
        var revoked = false
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if Self.grantsAccess(transaction) { entitled = true }
            if Self.matches(transaction, Self.trialID) {
                start = min(start ?? .distantFuture, transaction.originalPurchaseDate)
                signed = max(signed, transaction.signedDate)
            }
        }
        if start == nil, !entitled, let last = await StoreKit.Transaction.latest(for: Self.trialID),
           case .verified(let transaction) = last, transaction.productID == Self.trialID {
            // Already redeemed but no longer in current entitlements.
            revoked = true
        }
        guard reading == revision, !Task.isCancelled else { return }
        paid = entitled
        trialStart = start
        trialRevoked = revoked
        signedThrough = signed
        checked = true
        if entitled { message = nil }
    }

    func listen() async {
        for await update in StoreKit.Transaction.updates {
            if Task.isCancelled { return }
            guard case .verified(let transaction) = update,
                  [Self.productID, Self.trialID].contains(transaction.productID) else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func loadProduct() async {
        guard !paid, !loading, product == nil || (plan == .free && trialProduct == nil) else { return }
        loading = true
        defer { loading = false }
        do {
            let products = try await Product.products(for: [Self.productID, Self.trialID])
            guard !Task.isCancelled else { return }
            product = products.first { $0.id == Self.productID && $0.type == .nonConsumable && $0.price > 0 }
            // A storefront misconfiguration must never turn a free button into a paid one.
            trialProduct = products.first { $0.id == Self.trialID && $0.type == .nonConsumable && $0.price == 0 }
            message = product == nil ? "The App Store couldn’t load Pro. You can keep using Free." : nil
        } catch {
            if !Task.isCancelled { message = "Couldn’t load the price. Check your connection and try again." }
        }
    }

    func purchase(using buy: (Product) async throws -> Product.PurchaseResult) async {
        guard !paid, let product else { return }
        await order(product, using: buy)
    }

    func startTrial(using buy: (Product) async throws -> Product.PurchaseResult) async {
        guard canStartTrial, let trialProduct else { return }
        await order(trialProduct, using: buy)
    }

    private func order(_ item: Product, using buy: (Product) async throws -> Product.PurchaseResult) async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await buy(item) {
            case .success(.verified(let transaction)) where Self.matches(transaction, item.id):
                revision &+= 1
                checked = true
                if item.id == Self.productID {
                    paid = true
                } else {
                    trialStart = transaction.originalPurchaseDate
                    signedThrough = transaction.signedDate
                    trialRevoked = false
                }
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
            if plan == .free { message = "No Pro purchase was found for this Apple Account." }
            if plan == .expired { message = "The trial has ended. No lifetime purchase was found." }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = "Couldn’t restore purchases. Check your Apple Account and connection."
        }
    }
}
