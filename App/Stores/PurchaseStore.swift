import Foundation
import StoreKit

/// App Store product identifiers. They must match the subscriptions created in App Store Connect
/// (one subscription group, three auto-renewable subscriptions).
enum ProductID {
    static let yearly = "handtone.yearly"
    static let weekly = "handtone.weekly"
    /// The cheaper yearly plan shown once, after someone backs out of a purchase.
    static let yearlyOffer = "handtone.yearly.offer"

    static let all = [yearly, weekly, yearlyOffer]
}

/// Subscriptions with StoreKit 2. No third-party SDK and no server: entitlements come straight
/// from the App Store on the device. Published values change on the main thread only.
final class PurchaseStore: ObservableObject {
    enum Outcome {
        case purchased, cancelled, pending, failed
    }

    @Published private(set) var products: [String: Product] = [:]
    /// True once the product list has been asked for, whether or not it arrived.
    @Published private(set) var didLoadProducts = false
    @Published private(set) var hasSubscription = false
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    /// Tester builds (sideloaded, compiled with HANDTONE_TESTER) can open the app without buying,
    /// because a free Apple ID cannot reach the App Store's subscriptions. Never in App Store builds.
    @Published var testerUnlocked: Bool {
        didSet { UserDefaults.standard.set(testerUnlocked, forKey: PurchaseStore.testerKey) }
    }

    static var testerUnlockAvailable: Bool {
        #if HANDTONE_TESTER
        return true
        #else
        return false
        #endif
    }

    var isUnlocked: Bool {
        hasSubscription || (PurchaseStore.testerUnlockAvailable && testerUnlocked)
    }

    private static let testerKey = "handtone.testerUnlocked.v1"
    private var updatesTask: Task<Void, Never>?

    init() {
        testerUnlocked = UserDefaults.standard.bool(forKey: PurchaseStore.testerKey)
        // Purchases made elsewhere (another device, Ask to Buy, renewals, refunds) arrive here.
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
                await self?.refreshEntitlements()
            }
        }
        Task { [weak self] in
            await self?.loadProducts()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    func product(_ id: String) -> Product? {
        products[id]
    }

    func loadProducts() async {
        var found: [String: Product] = [:]
        do {
            for product in try await Product.products(for: ProductID.all) {
                found[product.id] = product
            }
        } catch {
            // Leave the list empty; the paywall explains that the store is unavailable.
        }
        let loaded = found
        await MainActor.run {
            self.products = loaded
            self.didLoadProducts = true
        }
        await refreshEntitlements()
    }

    func refreshEntitlements() async {
        var active = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil,
               ProductID.all.contains(transaction.productID) {
                active = true
            }
        }
        let value = active
        await MainActor.run {
            self.hasSubscription = value
        }
    }

    func purchase(_ product: Product) async -> Outcome {
        await setWorking(true)
        defer { Task { await self.setWorking(false) } }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    await report("The App Store could not verify this purchase.")
                    return .failed
                }
                await transaction.finish()
                await refreshEntitlements()
                return .purchased
            case .userCancelled:
                return .cancelled
            case .pending:
                await report("Your purchase is waiting for approval. Handtone unlocks as soon as it is approved.")
                return .pending
            @unknown default:
                return .failed
            }
        } catch {
            await report(error.localizedDescription)
            return .failed
        }
    }

    func restore() async {
        await setWorking(true)
        defer { Task { await self.setWorking(false) } }
        do {
            try await AppStore.sync()
        } catch {
            await report(error.localizedDescription)
            return
        }
        await refreshEntitlements()
        let found = await MainActor.run { self.hasSubscription }
        if !found {
            await report("No active Handtone subscription was found for this Apple ID.")
        }
    }

    private func setWorking(_ value: Bool) async {
        await MainActor.run { self.isWorking = value }
    }

    private func report(_ text: String) async {
        await MainActor.run { self.errorMessage = text }
    }
}
