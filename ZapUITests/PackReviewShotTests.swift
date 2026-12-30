import XCTest
import UIKit

/// The paywall as App Review meets it (DEBUG `-zapScene packs`, plans from Zap.storekit): the packs, both bundles and each
/// plan's terms. Only writes files when /private/tmp/zap-review-shot.flag exists, so the regular UI suite just checks.
final class PackReviewShotTests: XCTestCase {
    private let prefix = "com.blainemiller.zap"

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testPaywallReviewScreenshots() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-zapScene", "packs", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(element(app, "SuiteShowcaseHeadline").waitForExistence(timeout: 30), "pack sheet did not open")
        XCTAssertTrue(element(app, "SuiteOffer.\(prefix).pack.popculture").waitForExistence(timeout: 20))
        let write = FileManager.default.fileExists(atPath: "/private/tmp/zap-review-shot.flag")
        func shot(_ name: String) {
            let s = XCUIScreen.main.screenshot()
            let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
            if write { try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/zap-review-\(name)\(UIDevice.current.userInterfaceIdiom == .pad ? "-ipad" : "").png")) }
        }
        shot("packs")
        // 2.1(b): every plan is reachable from the bundle's card, each with its terms beside the button (3.1.2(c)).
        for tier in ["playerwon", "ultimate"] {
            let bundle = element(app, "SuiteBundle.\(tier == "playerwon" ? "playerWon" : tier)")
            for _ in 0..<14 where !(bundle.exists && bundle.isHittable) { element(app, "SuiteShowcasePage").swipeUp(velocity: .slow) }
            if !bundle.exists { XCTAssertTrue(bundle.waitForExistence(timeout: 10), "\(tier) bundle must be offered") }
            bundle.tap()
            for period in ["yearly", "monthly"] {
                let tile = element(app, "SuiteOffer.\(prefix).suite.\(tier).\(period)")
                XCTAssertTrue(tile.waitForExistence(timeout: 10), "\(tier) \(period) plan")
                tile.tap()
                let terms = element(app, "SuiteRenewalLine")
                XCTAssertTrue(terms.waitForExistence(timeout: 5))
                XCTAssertTrue(terms.label.contains("Renews automatically until you cancel"), terms.label)
            }
            shot(tier)
        }
        app.terminate()
    }

    /// Accessibility-size text: the sheet must still lay out, with the buy button in view.
    func testLargeTextShot() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-zapScene", "packs", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let buy = element(app, "SuiteShowcaseBuy")
        XCTAssertTrue(buy.waitForExistence(timeout: 30))
        XCTAssertTrue(buy.isHittable)
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = "packs-xl"; a.lifetime = .keepAlways; add(a)
        if FileManager.default.fileExists(atPath: "/private/tmp/zap-review-shot.flag") {
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/zap-review-packs-xl\(UIDevice.current.userInterfaceIdiom == .pad ? "-ipad" : "").png"))
        }
        app.terminate()
    }
}
