import XCTest

/// App Review screenshot of the Ultimate Lifetime purchase. Runs on the ZapReview scheme, which loads Zap.storekit,
/// so the real pack sheet shows the real purchase rows.
final class ReviewShotUITests: XCTestCase {
    func testLifetimeReviewScreenshot() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-zapScene", "packs", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["packs.title"].waitForExistence(timeout: 30), "pack sheet did not open")
        let card = app.descendants(matching: .any)["packs.playerWon.lifetime"]
        for _ in 0..<10 where !(card.exists && card.isHittable) { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the lifetime card must load from the StoreKit configuration")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "review-lifetime"; a.lifetime = .keepAlways; add(a)
        app.terminate()
    }
}
