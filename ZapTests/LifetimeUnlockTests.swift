import XCTest
import MillerSuite
import StoreKit
@testable import Zap

/// Ultimate Lifetime (one payment, every app and game): the plumbing around the card and the offer-code button.
/// What the store returns is covered where a real StoreKit exists; here the ids and rules that must match App Store Connect.
@MainActor
final class LifetimeUnlockTests: XCTestCase {
    private var expectedID: String { PlayerWon.bundleID.replacingOccurrences(of: "-", with: "_") + ".suite.ultimate.lifetime" }

    func testTheLifetimeProductIsListedForSaleForUltimateOnly() {
        let ids = StoreKitSuiteSource.productIDs(bundleID: PlayerWon.bundleID, family: .game)
        XCTAssertEqual(ids.filter { SuiteProductID.parse($0)?.period == .lifetime }, [expectedID])
        XCTAssertEqual(SuiteProductID.parse(expectedID)?.tier, .ultimate)
        XCTAssertTrue(SuiteProductID.parse(expectedID)?.belongs(to: PlayerWon.bundleID) ?? false)
    }

    func testNoLifetimeForPlayerWonOrTheSuiteTier() {
        XCTAssertNil(SuiteProductID.parse(PlayerWon.bundleID + ".suite.playerwon.lifetime"))
        XCTAssertNil(SuiteProductID.parse(PlayerWon.bundleID + ".suite.suite.lifetime"))
    }

    func testTheCardIsHiddenUntilTheStoreReturnsTheProduct() {
        let playerWon = PlayerWon(defaults: UserDefaults(suiteName: "zap.lifetime.\(UUID().uuidString)")!)
        XCTAssertNil(playerWon.lifetimeProduct, "no store products yet, so no lifetime card")
    }

    func testTheRedeemSheetIsOfferedOnIPhoneAndIPad() {
        XCTAssertTrue(SuiteOfferCode.isSupported)
    }

    func testTheLifetimeCopyIsTranslatedAndCarriesNoPrice() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Shared/Localizable.xcstrings not reachable from the test runner") }
        let strings = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]])
        for key in ["Ultimate Lifetime", "One payment. Every app and game, for good.", "Buy for %@", "Redeem offer code", SuiteCopy.lifetimeNote] {
            let locs = try XCTUnwrap(strings[key]?["localizations"] as? [String: Any], "missing string: \(key.prefix(40))")
            for locale in ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"] {
                XCTAssertNotNil(locs[locale], "\(key.prefix(40)) has no \(locale)")
            }
        }
        XCTAssertFalse(SuiteCopy.lifetimeNote.contains("$"))
    }
}
