import XCTest
import StoreKit
import StoreKitTest
import MillerSuite
@testable import Zap

/// The real StoreKit source for everything a simulator with no Apple Account can answer: products, buying and
/// entitlements. Apple's two account calls wait there for a sign-in that never comes, so they are stood in for:
/// `AppStore.sync()` (that restore asks for it is still checked) and `AppTransaction` (no verified answer; the
/// earlier-buyer rule has its own tests).
private struct NoAccountSource: PackPurchaseSource {
    final class Asked: @unchecked Sendable { var sync = false }
    let real = StoreKitPackSource()
    let asked = Asked()
    func ownedProductIDs() async -> Set<String> { await real.ownedProductIDs() }
    func products(for ids: [String]) async -> [Product] { await real.products(for: ids) }
    func purchase(_ id: String) async throws -> Bool {
        let bought = try await real.purchase(id)
        print("paywall step: bought \(id) \(bought)")
        return bought
    }
    func sync() async { asked.sync = true }
}

/// Every purchase the paywall sells, made for real against Zap.storekit: each pack through the app's own store
/// (buy, unlock, then restore on a fresh install), and each plan as a StoreKit entitlement. What a plan unlocks needs
/// an Apple-signed receipt, so that is covered by the entitlement tests with a test trust, not here.
@MainActor
final class PurchaseFlowTests: XCTestCase {
    private func session() throws -> SKTestSession {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Zap.storekit")
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    private func owned() async -> Set<String> {
        var ids = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result { ids.insert(tx.productID) }
        }
        return ids
    }

    private func scratch() -> UserDefaults {
        let name = "purchases.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testEveryPackBuysUnlocksAndRestores() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let source = NoAccountSource()
        let make = { PackStore(catalog: .live, source: source, freePickBackings: [MemoryFreePick()], defaults: self.scratch()) }
        let store = make()
        XCTAssertEqual(store.catalog.packs.count, 5)
        for pack in store.catalog.packs {
            XCTAssertFalse(store.isUnlocked(pack), "\(pack.slug) starts locked")
            print("paywall step: buying \(pack)")
            await store.buy(pack)
            XCTAssertNil(store.message)
            XCTAssertTrue(store.isUnlocked(pack), "\(pack.slug) unlocks when bought")
        }
        let reinstalled = make()
        print("paywall step: restoring")
        await reinstalled.restore()
        XCTAssertTrue(source.asked.sync, "restore asks Apple")
        for pack in reinstalled.catalog.packs { XCTAssertTrue(reinstalled.isUnlocked(pack), "\(pack.slug) comes back") }
    }

    func testEveryPlanCanBeBought() async throws {
        let session = try session()
        defer { session.clearTransactions() }
        let ids = StoreKitSuiteSource.productIDs(bundleID: PlayerWon.bundleID, family: .game)
        let products = try await Product.products(for: ids)
        XCTAssertEqual(Set(products.map(\.id)), Set(ids), "every plan is in the StoreKit configuration")
        XCTAssertEqual(products.count, 5, "two yearly, two monthly and lifetime")
        for product in products.sorted(by: { $0.id < $1.id }) {
            session.clearTransactions()
            guard case .success(let result) = try await product.purchase(), case .verified(let tx) = result else {
                return XCTFail("\(product.id) did not complete")
            }
            await tx.finish()
            let now = await owned()
            XCTAssertTrue(now.contains(product.id), "\(product.id) is not an entitlement after buying")
        }
    }
}
