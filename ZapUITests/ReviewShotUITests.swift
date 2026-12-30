import XCTest

/// App Review screenshots of every purchase Zap sells, taken on the real paywall with the local StoreKit configuration
/// (Zap.storekit). Each one is opened with `-PaywallFocus <product id>`, so that purchase is the one selected, and the
/// attachment is named after the product id.
final class ReviewShotUITests: XCTestCase {
    private let products = [
        "com.blainemiller.zap.pack.teamsports",
        "com.blainemiller.zap.pack.sportswheels",
        "com.blainemiller.zap.pack.popculture",
        "com.blainemiller.zap.pack.gamestech",
        "com.blainemiller.zap.pack.legends",
        "com.blainemiller.zap.suite.playerwon.monthly",
        "com.blainemiller.zap.suite.playerwon.yearly",
        "com.blainemiller.zap.suite.ultimate.monthly",
        "com.blainemiller.zap.suite.ultimate.yearly",
        "com.blainemiller.zap.suite.ultimate.lifetime",
    ]

    func testPurchaseReviewScreenshots() {
        for id in products {
            let app = XCUIApplication()
            app.launchArguments = ["-zapScene", "packs", "-PaywallFocus", id, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            let tile = app.descendants(matching: .any)["SuiteOffer.\(id)"]
            XCTAssertTrue(tile.waitForExistence(timeout: 40), "\(id) must be on the paywall, loaded from the StoreKit configuration")
            // The shared screen moves a bundle back to its yearly plan when offers update, so a plan is tapped, as a person would.
            if id.contains(".suite.") { tile.tap() }
            XCTAssertTrue(tile.isSelected, "\(id) must be the selected purchase")
            // App Review 3.1.2(c): what is billed, and whether it renews, stays beside the button.
            XCTAssertTrue(app.descendants(matching: .any)["SuiteRenewalLine"].exists, "\(id) has no terms line")
            Thread.sleep(forTimeInterval: 2) // the sheet and its pictures settle
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "review-\(id)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
}
