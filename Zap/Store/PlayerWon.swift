//
//  PlayerWon.swift
//  Zap
//
//  Player Won is a subscription (no lifetime) that unlocks every pack in every
//  Player Won game while it is active. It lives in the shared `MillerSuite`
//  package: Apple's own signed receipt is re-verified offline, and shared
//  between the owner's apps through a keychain group. Zap plugs in through the
//  local `PackEntitlementSource` seam by caching the actor's answer into a Bool
//  that `PackStore` reads synchronously (refreshed at launch, on foreground and
//  on every Transaction update).
//

import CryptoKit
import Foundation
import MillerSuite
import Observation
import os
import StoreKit

/// Synchronous, offline-safe cache of "does the Suite cover Zap right now".
final class PlayerWonBundle: PackEntitlementSource, @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<Bool>
    private let defaults: UserDefaults
    static let cacheKey = "zap.playerwon.cached"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = OSAllocatedUnfairLock(initialState: defaults.bool(forKey: Self.cacheKey))
    }

    var isActive: Bool { state.withLock { $0 } }

    func set(_ active: Bool) {
        state.withLock { $0 = active }
        defaults.set(active, forKey: Self.cacheKey)
    }
}

/// Trusts nothing: used if Apple's root certificate is somehow missing, so a
/// broken bundle can only ever fail closed (no subscription unlock).
private struct NoTrust: SuiteTrust {
    func leafKey(chain: [Data], at date: Date) throws -> P256.Signing.PublicKey { throw SuiteError.untrustedChain }
}

@Observable
@MainActor
final class PlayerWon {
    static let shared = PlayerWon()

    /// Zap's bundle id; Player Won product ids are `<this>.suite.<tier>.<period>`.
    static let bundleID = "com.blainemiller.zap"
    static let keychainGroup = "8ZVSPZYSVF.com.blainemiller.suite"
    /// Keychain service of the shared entitlement item (now explicit in MillerSuite).
    static let keychainService = "com.blainemiller.suite.entitlement"
    /// The private app registry, copied into Zap/Resources by scripts/sync-suite-registry.sh.
    /// Never committed (see .gitignore): the public package no longer lists the apps.
    static let registryResource = "miller-suite-registry"

    /// The suite catalog from the bundled registry. A missing or unreadable registry gives an
    /// empty catalog, so the verifier allows no bundle and Player Won never unlocks (fail closed).
    static func loadCatalog(bundle: Bundle = .main) -> SuiteCatalog {
        guard let url = bundle.url(forResource: registryResource, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? SuiteCatalog(registryJSON: data) else { return SuiteCatalog() }
        return catalog
    }

    let bundle: PlayerWonBundle
    private(set) var tier: SuiteTier?
    /// Ultimate Lifetime is owned: there is no plan left to sell this person.
    private(set) var ownsForGood = false
    private(set) var products: [Product] = []
    private(set) var isWorking = false
    private(set) var isLoadingProducts = false
    var message: String?
    private(set) var needsRefreshHint = false
    /// Called after every refresh so `PackStore` re-reads the cached bundle answer.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    @ObservationIgnored private let access: SuiteAccess?
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var hermetic = false

    /// Tiers a game sells.
    static var sellableTiers: [SuiteTier] { SuiteProductID.sellable(in: .game) }

    init(defaults: UserDefaults = .standard, access: SuiteAccess? = nil) {
        bundle = PlayerWonBundle(defaults: defaults)
        if let access {
            self.access = access
        } else {
            self.access = Self.makeAccess()
        }
        #if DEBUG
        if UITestMode.isActive {
            bundle.set(false)
            hermetic = true
        }
        #endif
    }

    private static func makeAccess() -> SuiteAccess {
        let rootURL = Bundle.main.url(forResource: "AppleRootCA-G3", withExtension: "cer")
        let trust: any SuiteTrust = rootURL.flatMap { try? Data(contentsOf: $0) }
            .map { AppleChainTrust(rootCertificateDER: $0) } ?? NoTrust()
        var envs: Set<SuiteEnvironment> = [.production]
        // TestFlight and App Review run the production build against the sandbox.
        if Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" { envs.insert(.sandbox) }
        #if DEBUG
        envs.formUnion([.sandbox, .xcode])
        #endif
        let catalog = loadCatalog()
        let verifier = SuiteVerifier(trust: trust, allowedBundleIDs: catalog.sellingBundleIDs,
                                     acceptedEnvironments: envs)
        return SuiteAccess(verifier: verifier,
                           stores: [KeychainEntitlementStore(accessGroup: keychainGroup, service: keychainService),
                                    CloudKitEntitlementStore(containerID: "iCloud.com.blainemiller.suite")],
                           own: StoreKitSuiteSource(bundleID: bundleID),
                           catalog: catalog)
    }

    var isActive: Bool { bundle.isActive }

    func start() {
        guard updates == nil, !hermetic else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result { await tx.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard let access, !hermetic else { return }
        let entitlement = await access.refresh()
        let covered = await access.covers(bundleID: Self.bundleID)
        bundle.set(covered)
        tier = covered ? entitlement?.tier : nil
        ownsForGood = covered && entitlement?.isLifetime == true
        needsRefreshHint = covered ? await access.shouldSuggestRefresh() : false
        onChange?()
        if products.isEmpty { await loadProducts() }
    }

    func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        let ids = StoreKitSuiteSource.productIDs(bundleID: Self.bundleID, family: .game)
        let found = (try? await Product.products(for: ids)) ?? []
        products = found.sorted { $0.price < $1.price }
    }

    func products(for tier: SuiteTier) -> [Product] {
        products.filter { SuiteProductID.parse($0.id)?.tier == tier }
    }

    /// The one-time Ultimate Lifetime product, once the store returns it.
    var lifetimeProduct: Product? {
        products.first { SuiteProductID.parse($0.id)?.period == .lifetime }
    }

    func buy(_ product: Product) async {
        isWorking = true
        defer { isWorking = false }
        do {
            if case .success(let result) = try await product.purchase(), case .verified(let tx) = result {
                await tx.finish()
                await refresh()
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Connects the two stores at launch and keeps them fresh.
@MainActor
enum PackWiring {
    private static var wired = false

    static func start() {
        if !wired {
            wired = true
            PackStore.shared.bundles = [PlayerWon.shared.bundle]
            PlayerWon.shared.onChange = { PackStore.shared.bundlesChanged() }
        }
        #if DEBUG
        if UITestMode.isActive { return }
        #endif
        PackStore.shared.start()
        PlayerWon.shared.start()
    }

    /// Foreground: re-read purchases, the free pick (iCloud may have synced) and the subscription.
    static func refresh() {
        #if DEBUG
        if UITestMode.isActive { return }
        #endif
        Task { await PackStore.shared.refresh(); await PlayerWon.shared.refresh() }
    }
}

// MARK: - Offering the plans

/// Shows the packs and plans on its own, rarely, to someone who keeps playing and has bought nothing (the shared rule: MillerSuite, SuiteOffer.swift).
/// A finished match is the win; the menu is the calm moment, so it can never land on a match or a result.
@MainActor
enum PlansOffer {
    static let center = makeCenter()

    private static func makeCenter() -> SuiteOfferCenter {
        let center = SuiteOfferCenter(
            policy: SuiteOfferPolicy(appID: PlayerWon.bundleID, rules: SuiteOfferRules(daysOfUse: 1, wins: 1, repeats: [.init(days: 30, wins: 20), .init(days: 90, wins: 20)])),
            productIDs: StoreKitSuiteSource.productIDs(bundleID: PlayerWon.bundleID, family: .game) + PackStore.shared.catalog.productIDs,
            ownership: {
                await PackStore.shared.refresh()
                await PlayerWon.shared.refresh()
                return await .check(alreadyPaid: PlayerWon.shared.isActive || PackStore.shared.hasPaid)
            })
        #if DEBUG
        center.isEnabled = !UITestMode.isActive
        #endif
        return center
    }
}

extension PackStore {
    /// Whether anything was ever paid for here: the game while it had a price, a pack or a plan. The free pack is not a purchase.
    var hasPaid: Bool { bundleActive || !ownedSlugs.isEmpty }
}
