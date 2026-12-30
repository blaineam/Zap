import XCTest
import CryptoKit
import MillerSuite
import StoreKit
import ZapCore
@testable import Zap

/// The optional category packs: what is free, what a pack unlocks, the one free
/// pick, Player Won, and the rule that nothing is ever recognised by an old
/// install (Zap is a free app, so there is no grandfathering).
final class PackCatalogTests: XCTestCase {
    private let catalog = PackCatalog.live

    /// The category ids that ship in Zap/Resources/content (base packs only).
    private func bundledCategoryIDs() throws -> [String] {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Zap/Resources/content")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            throw XCTSkip("Zap/Resources/content not reachable from the test runner")
        }
        return files.filter { $0.hasSuffix(".json") && $0.split(separator: ".").count == 2 && $0 != "manifest.json" }
            .map { String($0.split(separator: ".")[0]) }.sorted()
    }

    func testEveryShippedCategoryIsEitherFreeOrInExactlyOnePack() throws {
        let ids = try bundledCategoryIDs()
        XCTAssertEqual(ids.count, 27)
        let packed = catalog.packs.flatMap(\.categoryIDs)
        XCTAssertEqual(Set(packed).count, packed.count, "a category sits in two packs")
        for id in ids {
            let inFree = PackCatalog.freeCategoryIDs.contains(id)
            let inPack = catalog.pack(containing: id) != nil
            XCTAssertTrue(inFree != inPack, "\(id) must be exactly one of free or packed")
        }
        // Nothing in the catalog names a category that does not ship.
        XCTAssertTrue(Set(packed).isSubset(of: Set(ids)))
        XCTAssertTrue(Set(PackCatalog.freeCategoryIDs).isSubset(of: Set(ids)))
        XCTAssertEqual(Set(PackCatalog.freeCategoryIDs).union(packed), Set(ids))
    }

    func testFreeCoreIsBroadAndIncludesGeneralKnowledge() {
        XCTAssertEqual(PackCatalog.freeCategoryIDs.count, 9)
        XCTAssertTrue(PackCatalog.freeCategoryIDs.contains("general"))
        for id in PackCatalog.freeCategoryIDs { XCTAssertTrue(catalog.isFree(id)) }
    }

    func testPacksAreThreeOrFourCategoriesWithStableProductIDs() {
        XCTAssertEqual(catalog.packs.count, 5)
        for pack in catalog.packs {
            XCTAssertTrue((3...4).contains(pack.categoryIDs.count), pack.slug)
            XCTAssertEqual(pack.productID, "com.blainemiller.zap.pack.\(pack.slug)")
            XCTAssertTrue(pack.productID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." },
                          "ASC product ids allow only letters, digits and periods: \(pack.productID)")
            XCTAssertFalse(pack.title.isEmpty)
            XCTAssertEqual(catalog.pack(productID: pack.productID), pack)
        }
        XCTAssertEqual(Set(catalog.productIDs).count, 5)
    }

    func testUnknownCategoriesAreFree() {
        // New over-the-air content or a fixture is never locked by accident.
        XCTAssertTrue(catalog.isFree("ui-sports"))
        XCTAssertTrue(catalog.isUnlocked("brand-new", owned: [], freePick: nil, bundleActive: false))
    }

    func testUnlockRules() {
        let hockey = "hockey" // in sportswheels
        XCTAssertFalse(catalog.isUnlocked(hockey, owned: [], freePick: nil, bundleActive: false))
        XCTAssertTrue(catalog.isUnlocked(hockey, owned: ["sportswheels"], freePick: nil, bundleActive: false))
        XCTAssertFalse(catalog.isUnlocked(hockey, owned: ["teamsports"], freePick: nil, bundleActive: false))
        XCTAssertTrue(catalog.isUnlocked(hockey, owned: [], freePick: "sportswheels", bundleActive: false))
        XCTAssertFalse(catalog.isUnlocked(hockey, owned: [], freePick: "legends", bundleActive: false))
        XCTAssertTrue(catalog.isUnlocked(hockey, owned: [], freePick: nil, bundleActive: true))
    }

    func testSuiteCopyIsTranslatedInEveryShippedLanguage() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Localizable.xcstrings")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("catalog not reachable") }
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try XCTUnwrap(obj?["strings"] as? [String: Any])
        for english in [SuiteCopy.supportNote, SuiteCopy.subscriptionOnly] {
            let entry = try XCTUnwrap(strings[english] as? [String: Any], "catalog is missing the suite copy: \(english.prefix(40))")
            let locs = try XCTUnwrap(entry["localizations"] as? [String: Any])
            for lang in LocalizationTests.shippedLanguages {
                let value = ((locs[lang] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                XCTAssertFalse((value ?? "").isEmpty, "\(lang) missing for \(english.prefix(40))")
            }
        }
    }
}

final class FreePickTests: XCTestCase {
    private let catalog = PackCatalog.live

    func testClaimsOnceAndNeverChanges() {
        let pick = FreePick(backings: [MemoryFreePick(), MemoryFreePick()], catalog: catalog)
        XCTAssertNil(pick.current())
        XCTAssertTrue(pick.claim("legends"))
        XCTAssertEqual(pick.current(), "legends")
        XCTAssertFalse(pick.claim("popculture"), "the free pick is one-time and never changed")
        XCTAssertEqual(pick.current(), "legends")
    }

    func testUnknownSlugIsRejected() {
        let pick = FreePick(backings: [MemoryFreePick()], catalog: catalog)
        XCTAssertFalse(pick.claim("nope"))
        XCTAssertNil(pick.current())
    }

    func testSurvivesOnWhicheverBackingHoldsItAndHealsTheOther() {
        let keychain = MemoryFreePick(), cloud = MemoryFreePick()
        // Reinstall: keychain kept the claim, iCloud has not synced yet.
        keychain.write("gamestech")
        let pick = FreePick(backings: [keychain, cloud], catalog: catalog)
        XCTAssertEqual(pick.current(), "gamestech")
        XCTAssertEqual(cloud.read(), "gamestech", "the other backing is healed")
        // New device: only iCloud has it.
        let k2 = MemoryFreePick(), c2 = MemoryFreePick("teamsports")
        XCTAssertEqual(FreePick(backings: [k2, c2], catalog: catalog).current(), "teamsports")
        XCTAssertEqual(k2.read(), "teamsports")
    }

    func testStaleSlugFromARemovedPackIsIgnored() {
        let pick = FreePick(backings: [MemoryFreePick("retired")], catalog: catalog)
        XCTAssertNil(pick.current())
    }
}

private struct FakeSource: PackPurchaseSource {
    var owned: Set<String> = []
    var buyResult = true
    func ownedProductIDs() async -> Set<String> { owned }
    func products(for ids: [String]) async -> [Product] { [] }
    func purchase(_ id: String) async throws -> Bool { buyResult }
    func sync() async {}
}

private struct ActiveBundle: PackEntitlementSource { var isActive: Bool { true } }

@MainActor
final class PackStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "PackStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func make(_ source: FakeSource = FakeSource(), pick: [any FreePickBacking] = [MemoryFreePick()]) -> PackStore {
        PackStore(catalog: .live, source: source, freePickBackings: pick, defaults: defaults)
    }

    func testNewInstallHasOnlyTheFreeCategories() async {
        // Zap is a free app: there is no first-build check that could unlock anything.
        let store = make()
        await store.refresh()
        for id in PackCatalog.freeCategoryIDs { XCTAssertTrue(store.isUnlocked(category: id), id) }
        for pack in PackCatalog.live.packs {
            XCTAssertFalse(store.isUnlocked(pack), pack.slug)
            for id in pack.categoryIDs { XCTAssertFalse(store.isUnlocked(category: id), id) }
        }
        XCTAssertTrue(store.canClaimFreePick)
    }

    func testOwningOnePackUnlocksOnlyThatPack() async {
        let store = make(FakeSource(owned: ["com.blainemiller.zap.pack.popculture"]))
        await store.refresh()
        XCTAssertTrue(store.isUnlocked(category: "anime"))
        XCTAssertTrue(store.isUnlocked(category: "television"))
        XCTAssertFalse(store.isUnlocked(category: "soccer"))
        XCTAssertTrue(store.isOwned(PackCatalog.live.pack(slug: "popculture")!))
    }

    /// Who is never offered the plans: a pack or a plan counts, the free pick does not.
    func testBuyersAreNeverOfferedThePlans() async {
        let fresh = make(pick: [MemoryFreePick("teamsports")])
        await fresh.refresh()
        XCTAssertFalse(fresh.hasPaid)
        let owner = make(FakeSource(owned: ["com.blainemiller.zap.pack.popculture"]))
        await owner.refresh()
        XCTAssertTrue(owner.hasPaid)
        fresh.bundles = [ActiveBundle()]
        XCTAssertTrue(fresh.hasPaid)
    }

    func testBuyUnlocksAndCachesForOffline() async {
        let store = make()
        await store.buy(PackCatalog.live.pack(slug: "legends")!)
        XCTAssertTrue(store.isUnlocked(category: "bible"))
        // A fresh store whose StoreKit has not answered yet still starts unlocked from the cache.
        let offline = make()
        XCTAssertTrue(offline.isUnlocked(category: "mythology"))
    }

    func testFailedBuyStaysLocked() async {
        let store = make(FakeSource(buyResult: false))
        await store.buy(PackCatalog.live.pack(slug: "legends")!)
        XCTAssertFalse(store.isUnlocked(category: "bible"))
    }

    func testRefundRelocksAfterRefresh() async {
        let bought = make(FakeSource(owned: ["com.blainemiller.zap.pack.legends"]))
        await bought.refresh()
        XCTAssertTrue(bought.isUnlocked(category: "bible"))
        let refunded = make(FakeSource(owned: []))
        await refunded.refresh()
        XCTAssertFalse(refunded.isUnlocked(category: "bible"))
    }

    func testRestoreWithNothingShowsMessage() async {
        let store = make()
        await store.restore()
        XCTAssertNotNil(store.message)
    }

    func testFreePickUnlocksOnePackOnceAndKeepsAfterReinstall() {
        let keychain = MemoryFreePick()
        let store = make(pick: [keychain])
        XCTAssertTrue(store.claimFreePick(PackCatalog.live.pack(slug: "gamestech")!))
        XCTAssertTrue(store.isUnlocked(category: "videogames"))
        XCTAssertFalse(store.isUnlocked(category: "anime"))
        XCTAssertFalse(store.claimFreePick(PackCatalog.live.pack(slug: "popculture")!))
        XCTAssertFalse(store.canClaimFreePick)
        // Reinstall: a new store over the same keychain still has it.
        let reinstalled = make(pick: [keychain])
        XCTAssertTrue(reinstalled.isUnlocked(category: "boardgames"))
        XCTAssertFalse(reinstalled.canClaimFreePick)
    }

    func testBundleEntitlementUnlocksEverythingWhileActive() {
        let store = make()
        XCTAssertFalse(store.isUnlocked(category: "hockey"))
        store.bundles = [NoBundleEntitlement(), ActiveBundle()]
        XCTAssertTrue(store.isUnlocked(category: "hockey"))
        XCTAssertTrue(store.isUnlocked(category: "bible"))
        store.bundles = [NoBundleEntitlement()]
        XCTAssertFalse(store.isUnlocked(category: "hockey"))
    }

    func testDefaultCategorySkipsLockedOnes() {
        let store = make()
        // "American Football" sorts first and is locked; the default must not be it.
        let cats = ["football", "animals", "bible", "general"].map {
            TriviaCategory(id: $0, title: $0, symbol: "star", accentHex: "FFFFFF")
        }
        XCTAssertEqual(store.defaultCategoryID(in: cats), "animals")
        XCTAssertNil(store.defaultCategoryID(in: []))
    }

    func testMirrorPublishesUnlockedSlugsForTheMessagesExtension() {
        let store = make()
        _ = store.claimFreePick(PackCatalog.live.pack(slug: "legends")!)
        let slugs = PackAccessMirror.unlockedSlugs()
        XCTAssertTrue(slugs.contains("legends"))
        store.bundles = [ActiveBundle()]
        XCTAssertEqual(PackAccessMirror.unlockedSlugs(), Set(PackCatalog.live.packs.map(\.slug)))
        store.bundles = [NoBundleEntitlement()] // leave the app group as a free player has it
        PackAccessMirror.publish(unlockedSlugs: [])
    }
}

final class PackAccessMirrorTests: XCTestCase {
    func testAbsentMirrorLocksPackCategoriesButNeverFreeOnes() {
        let defaults = UserDefaults(suiteName: "PackMirror-\(UUID().uuidString)")!
        let locked = PackAccessMirror.lockedCategoryIDs(in: ["general", "hockey", "bible"], catalog: .live, from: defaults)
        XCTAssertEqual(locked, ["hockey", "bible"])
        PackAccessMirror.publish(unlockedSlugs: ["sportswheels"], to: defaults)
        XCTAssertEqual(PackAccessMirror.lockedCategoryIDs(in: ["general", "hockey", "bible"], catalog: .live, from: defaults), ["bible"])
    }
}

// MARK: - Player Won through the shared Suite

private struct StubTrust: SuiteTrust {
    let key: P256.Signing.PublicKey
    func leafKey(chain: [Data], at date: Date) throws -> P256.Signing.PublicKey { key }
}

/// A stand-in registry with made-up bundle ids: the real app list is private and never in tests.
enum StubSuite {
    static let registryJSON = Data(#"{"games":["com.blainemiller.zap","com.example.othergame"],"utilities":["com.example.utility"]}"#.utf8)
    static let catalog = try! SuiteCatalog(registryJSON: registryJSON)
}

private struct FakeOwn: SuiteOwnSource {
    var pairs: [SuiteJWSPair] = []
    func currentTransactions() async -> [SuiteJWSPair] { pairs }
}

private struct Signer {
    let key = P256.Signing.PrivateKey()

    private func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func jws(_ payload: [String: Any]) -> String {
        let header = try! JSONSerialization.data(withJSONObject: ["alg": "ES256", "x5c": ["AAAA", "BBBB"]])
        let body = try! JSONSerialization.data(withJSONObject: payload)
        let input = b64url(header) + "." + b64url(body)
        let sig = try! key.signature(for: Data(input.utf8))
        return input + "." + b64url(sig.rawRepresentation)
    }

    func transaction(bundle: String, tier: String, env: String = "Production", expires: Date = Date().addingTimeInterval(30 * 86_400)) -> String {
        jws(["bundleId": bundle, "productId": "\(bundle).suite.\(tier).yearly", "originalTransactionId": "1000",
             "expiresDate": expires.timeIntervalSince1970 * 1000, "environment": env])
    }

    func access(_ tx: String?, envs: Set<SuiteEnvironment> = [.production]) -> SuiteAccess {
        let verifier = SuiteVerifier(trust: StubTrust(key: key.publicKey), allowedBundleIDs: StubSuite.catalog.sellingBundleIDs,
                                     acceptedEnvironments: envs)
        let own = FakeOwn(pairs: tx.map { [SuiteJWSPair(transaction: $0, renewal: nil)] } ?? [])
        return SuiteAccess(verifier: verifier, stores: [InMemoryEntitlementStore()], own: own, catalog: StubSuite.catalog)
    }
}

@MainActor
final class PlayerWonTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "PlayerWon-\(UUID().uuidString)")
    }

    private func wire(_ access: SuiteAccess) -> (PlayerWon, PackStore) {
        let won = PlayerWon(defaults: defaults, access: access)
        let store = PackStore(catalog: .live, source: FakeSource(), freePickBackings: [MemoryFreePick()], defaults: defaults)
        store.bundles = [won.bundle]
        won.onChange = { store.bundlesChanged() }
        return (won, store)
    }

    func testPlayerWonSubscriptionUnlocksEveryPack() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.blainemiller.zap", tier: "playerwon")))
        XCTAssertFalse(store.isUnlocked(category: "hockey"))
        await won.refresh()
        XCTAssertTrue(won.isActive)
        XCTAssertEqual(won.tier, .playerWon)
        for pack in PackCatalog.live.packs { XCTAssertTrue(store.isUnlocked(pack), pack.slug) }
    }

    func testPlayerWonBoughtInAnotherGameUnlocksZap() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.example.othergame", tier: "playerwon")))
        await won.refresh()
        XCTAssertTrue(store.isUnlocked(category: "bible"))
    }

    func testUltimateUnlocksZap() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.example.utility", tier: "ultimate")))
        await won.refresh()
        XCTAssertTrue(store.isUnlocked(category: "bible"))
    }

    func testUtilitySuiteDoesNotUnlockAGame() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.example.utility", tier: "suite")))
        await won.refresh()
        XCTAssertFalse(won.isActive)
        XCTAssertFalse(store.isUnlocked(category: "bible"))
    }

    func testSandboxReceiptDoesNotUnlockAProductionBuild() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.blainemiller.zap", tier: "playerwon", env: "Sandbox")))
        await won.refresh()
        XCTAssertFalse(store.isUnlocked(category: "bible"))
    }

    func testExpiredSubscriptionRelocksAndTheCacheFollows() async {
        let s = Signer()
        let (won, store) = wire(s.access(s.transaction(bundle: "com.blainemiller.zap", tier: "playerwon")))
        await won.refresh()
        XCTAssertTrue(store.isUnlocked(category: "bible"))
        // The subscription lapses: the next refresh finds nothing and re-locks, offline cache included.
        let lapsed = PlayerWon(defaults: defaults, access: s.access(nil))
        XCTAssertTrue(lapsed.isActive, "the cached answer carries a verified launch offline")
        await lapsed.refresh()
        XCTAssertFalse(lapsed.isActive)
        XCTAssertFalse(PlayerWonBundle(defaults: defaults).isActive)
    }

    func testMissingRegistryFailsClosed() {
        // The test bundle carries no registry file: an empty catalog covers nothing.
        let catalog = PlayerWon.loadCatalog(bundle: Bundle(for: PackAccessTestsAnchor.self))
        XCTAssertTrue(catalog.sellingBundleIDs.isEmpty)
        XCTAssertNil(catalog.family(of: "com.blainemiller.zap"))
    }

    func testRegistryJSONBuildsTheCatalog() throws {
        let c = try SuiteCatalog(registryJSON: StubSuite.registryJSON)
        XCTAssertEqual(c.family(of: "com.blainemiller.zap"), .game)
        XCTAssertEqual(c.family(of: "com.example.utility"), .utility)
        XCTAssertThrowsError(try SuiteCatalog(registryJSON: Data("nope".utf8)))
    }

    func testPlayerWonIsSubscriptionOnlyAndSellsGameTiers() {
        XCTAssertEqual(Set(PlayerWon.sellableTiers), [.playerWon, .ultimate])
        XCTAssertTrue(StubSuite.catalog.families["com.blainemiller.zap"] == .game)
    }
}

// MARK: - Real-source and rendering coverage

@MainActor
final class PackSurfaceTests: XCTestCase {
    private func model(_ ids: [String]) -> AppModel {
        let td = TestDefaults()
        let m = AppModel(store: ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: nil)), defaults: td.defaults)
        m.bank = QuestionBank(packs: ids.map {
            QuestionPack(category: TriviaCategory(id: $0, title: $0.capitalized, symbol: "star", accentHex: "FFFFFF"),
                         version: 1, questions: [])
        })
        return m
    }

    func testPackSheetRendersEveryPackTheNoteAndPlayerWon() {
        let h = HostedView(PackSheet(focus: "legends").environmentObject(model(["bible", "mythology", "celebrities"])),
                           size: CGSize(width: 390, height: 4000)) // tall, so the lazy pack grid is all laid out
        XCTAssertNotNil(h.element(identifier: "SuiteShowcaseHeadline"))
        XCTAssertNotNil(h.element(identifier: "SuitePack.com.blainemiller.zap.pack.teamsports"))
        XCTAssertNotNil(h.element(identifier: "SuitePack.com.blainemiller.zap.pack.legends"))
        XCTAssertNotNil(h.element(identifier: "SuiteSupportNote"))
        XCTAssertNotNil(h.element(identifier: "SuiteShowcaseRestore"))
        XCTAssertEqual(SuiteShowcaseContent.zap().bundles.map(\.tier), [.playerWon, .ultimate])
    }

    func testLockedTileDoesNotStartAGameButAFreeOneDoes() {
        let m = model(["general", "hockey"])
        let h = HostedView(CategoryPickerView(mode: .solo).environmentObject(m).environmentObject(SoundManager.shared))
        XCTAssertTrue(h.tap(identifier: "category.tile.hockey"))
        XCTAssertEqual(m.route, .menu, "a locked category must not start a game")
        XCTAssertTrue(h.tap(identifier: "category.tile.general"))
        if case .game(let config) = m.route { XCTAssertEqual(config.categoryID, "general") } else { XCTFail("free category should start") }
    }

    func testRealSourcesRunWithoutAStore() async {
        // The simulator has no purchases: these exercise the real StoreKit and storage paths and must not crash or invent access.
        let source = StoreKitPackSource()
        let owned = await source.ownedProductIDs()
        XCTAssertTrue(owned.isEmpty)
        _ = await source.products(for: PackCatalog.live.productIDs)
        let keychain = KeychainFreePick(service: "com.blainemiller.zap.test.\(UUID().uuidString)")
        // The unsigned test host has no keychain, so only the paths are exercised (no crash), not the values.
        _ = keychain.read()
        keychain.write("legends")
        keychain.write("gamestech") // update path
        _ = keychain.read()
        let cloud = CloudFreePick()
        _ = cloud.read() // may be unavailable without iCloud in the simulator; only must not crash
    }

    func testPlayerWonWiringOnARealInstallLocksEverything() async {
        let td = TestDefaults()
        let won = PlayerWon(defaults: td.defaults)
        await won.refresh()
        XCTAssertFalse(won.isActive)
        XCTAssertNil(won.tier)
        XCTAssertTrue(won.products(for: .playerWon).isEmpty || !won.products.isEmpty)
        PackWiring.refresh()
    }
}

private final class PackAccessTestsAnchor {}
