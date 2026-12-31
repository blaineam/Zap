//
//  PackStore.swift
//  Zap
//
//  StoreKit + entitlement state for the optional category packs. One
//  non-consumable per pack; the free pick and Player Won are folded in through
//  `PackCatalog.isUnlocked`. Gating is decided only when a game is created.
//

import Foundation
import Observation
import StoreKit
import ZapCore

/// Where purchase facts come from, so tests can drive the store.
protocol PackPurchaseSource: Sendable {
    func ownedProductIDs() async -> Set<String>
    func products(for ids: [String]) async -> [Product]
    func purchase(_ id: String) async throws -> Bool
    func sync() async
}

struct StoreKitPackSource: PackPurchaseSource {
    func ownedProductIDs() async -> Set<String> {
        var out: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.revocationDate == nil { out.insert(tx.productID) }
        }
        return out
    }

    func products(for ids: [String]) async -> [Product] {
        (try? await Product.products(for: ids)) ?? []
    }

    func purchase(_ id: String) async throws -> Bool {
        guard let product = await products(for: [id]).first else { return false }
        switch try await product.purchase() {
        case .success(let result):
            if case .verified(let tx) = result { await tx.finish(); return true }
            return false
        default:
            return false
        }
    }

    func sync() async { try? await AppStore.sync() }
}

@Observable
@MainActor
final class PackStore {
    static let shared = PackStore()

    let catalog: PackCatalog
    private(set) var ownedSlugs: Set<String>
    private(set) var freePickSlug: String?
    private(set) var bundleActive = false
    private(set) var products: [String: Product] = [:]
    private(set) var isWorking = false
    var message: String?

    /// Additional entitlement sources (Player Won). Any active one unlocks every pack.
    var bundles: [any PackEntitlementSource] = [NoBundleEntitlement()] {
        didSet { applyBundles() }
    }

    @ObservationIgnored private let source: PackPurchaseSource
    @ObservationIgnored private let freePick: FreePick
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let cacheKey = "zap.packs.owned.cached"
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var hermeticUnlocked = false

    /// The last verified answer is cached so packs stay unlocked offline; it is
    /// re-checked on every launch and foreground.
    init(catalog: PackCatalog? = nil,
         source: PackPurchaseSource = StoreKitPackSource(),
         freePickBackings: [any FreePickBacking]? = nil,
         defaults: UserDefaults = .standard) {
        var cat = catalog ?? .live
        var backings = freePickBackings ?? [KeychainFreePick(), CloudFreePick()]
        var cached = Set(defaults.stringArray(forKey: Self.cacheKey) ?? [])
        #if DEBUG
        if catalog == nil, UITestMode.isActive {
            cat = UITestFixtures.packCatalog
            backings = [MemoryFreePick()]
            cached = []
            if Self.hermeticUnlockedAll { hermeticUnlocked = true; cached = Set(cat.packs.map(\.slug)) }
        }
        #endif
        self.catalog = cat
        self.source = source
        self.defaults = defaults
        self.freePick = FreePick(backings: backings, catalog: cat)
        self.ownedSlugs = cached.filter { cat.pack(slug: $0) != nil }
        self.freePickSlug = freePick.current()
        applyBundles()
    }

    #if DEBUG
    /// Hermetic UI-test mode has no App Store, so it runs unlocked unless the
    /// test passes `-ZapUITestFree 1` to see the free app.
    static var hermeticUnlockedAll: Bool {
        guard UITestMode.isActive else { return false }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ZapUITestFree"), i + 1 < args.count else { return true }
        return args[i + 1] != "1"
    }
    #endif

    // MARK: Queries

    func isUnlocked(category id: String) -> Bool {
        catalog.isUnlocked(id, owned: ownedSlugs, freePick: freePickSlug, bundleActive: bundleActive)
    }

    func isUnlocked(_ pack: CategoryPack) -> Bool {
        bundleActive || ownedSlugs.contains(pack.slug) || freePickSlug == pack.slug
    }

    func isOwned(_ pack: CategoryPack) -> Bool { ownedSlugs.contains(pack.slug) }

    var canClaimFreePick: Bool { freePickSlug == nil }

    func price(for pack: CategoryPack) -> String? {
        #if DEBUG
        if let preview = previewPrices[pack.productID] { return preview }
        // UI-test mode has no App Store: the free app sells each pack at the list price.
        if UITestMode.isActive { return "$1.99" }
        #endif
        return products[pack.productID]?.displayPrice
    }

    #if DEBUG
    /// Store-screenshot scene only (`-zapScene packs`): the products are not loadable in a simulator
    /// before App Review approves them, so the paywall is photographed with the real list prices.
    var previewPrices: [String: String] = [:]
    func enablePricePreview() {
        previewPrices = Dictionary(uniqueKeysWithValues: catalog.packs.map { ($0.productID, "$1.99") })
    }
    #endif

    // MARK: Lifecycle

    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result { await tx.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    func refresh() async {
        freePickSlug = freePick.current()
        if hermeticUnlocked { applyBundles(); return }
        // Prices are asked for at once: reading what is owned may not hold them back.
        async let prices: Void = loadMissingProducts()
        let ids = await source.ownedProductIDs()
        setOwned(Set(ids.compactMap { catalog.pack(productID: $0)?.slug }))
        await prices
    }

    private func loadMissingProducts() async {
        if products.isEmpty {
            let found = await source.products(for: catalog.productIDs)
            products = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        }
    }

    func buy(_ pack: CategoryPack) async {
        isWorking = true
        defer { isWorking = false }
        do {
            if try await source.purchase(pack.productID) {
                setOwned(ownedSlugs.union([pack.slug]))
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        isWorking = true
        defer { isWorking = false }
        await source.sync()
        await refresh()
        if ownedSlugs.isEmpty && !bundleActive {
            message = String(localized: "No earlier purchase was found for this Apple Account.")
        }
    }

    /// One-time free pick. Returns false if one was already claimed.
    @discardableResult
    func claimFreePick(_ pack: CategoryPack) -> Bool {
        let ok = freePick.claim(pack.slug)
        freePickSlug = freePick.current()
        publishMirror()
        return ok
    }

    private func setOwned(_ slugs: Set<String>) {
        ownedSlugs = slugs
        defaults.set(Array(slugs), forKey: Self.cacheKey)
        applyBundles()
    }

    /// Re-read the bundle sources (Player Won refreshed its cached answer).
    func bundlesChanged() { applyBundles() }

    /// First category the player may start right now, so a default selection is never a locked one.
    func defaultCategoryID(in categories: [TriviaCategory]) -> String? {
        categories.first { isUnlocked(category: $0.id) }?.id ?? categories.first?.id
    }

    private func applyBundles() {
        bundleActive = hermeticUnlocked || bundles.contains { $0.isActive }
        publishMirror()
    }

    /// Hands the iMessage extension (a separate process and bundle id) what it needs to lock tiles.
    private func publishMirror() {
        let slugs = bundleActive ? Set(catalog.packs.map(\.slug)) : ownedSlugs.union(freePickSlug.map { [$0] } ?? [])
        PackAccessMirror.publish(unlockedSlugs: slugs)
    }
}
