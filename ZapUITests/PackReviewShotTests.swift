import XCTest
import UIKit

/// App Store review screenshots for the pack and Player Won purchase screens (DEBUG `-zapScene packs`
/// shows the real paywall with the list prices). Only writes files when /private/tmp/zap-review-shot.flag
/// exists, so the regular UI suite just checks the sheet opens.
final class PackReviewShotTests: XCTestCase {
    func testPaywallReviewScreenshots() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-zapScene", "packs", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["packs.title"].waitForExistence(timeout: 30), "pack sheet did not open")
        XCTAssertTrue(app.descendants(matching: .any)["packs.buy.teamsports"].waitForExistence(timeout: 10))
        let write = FileManager.default.fileExists(atPath: "/private/tmp/zap-review-shot.flag")
        func shot(_ name: String) {
            let s = XCUIScreen.main.screenshot()
            let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
            if write { try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/zap-review-\(name)\(UIDevice.current.userInterfaceIdiom == .pad ? "-ipad" : "").png")) }
        }
        shot("packs")
        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        _ = app.descendants(matching: .any)["packs.playerWon"].waitForExistence(timeout: 5)
        XCTAssertTrue(app.descendants(matching: .any)["packs.playerWon.billingNote"].exists, "3.1.2(c): trial length, billed price and auto-renew wording must sit by the subscribe button")
        for t in ["playerwon", "ultimate"] { for per in ["yearly", "monthly"] {
            XCTAssertTrue(app.descendants(matching: .any)["packs.playerWon.plan.\(t).\(per)"].exists, "2.1(b): \(t) \(per) plan must be visible without any extra tap")
        } }
        shot("playerwon")
        app.terminate()
    }

    /// Accessibility-size text: the sheet must still lay out (chips wrap, buttons stack).
    func testLargeTextShot() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-zapScene", "packs", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["packs.buy.teamsports"].waitForExistence(timeout: 30))
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = "packs-xl"; a.lifetime = .keepAlways; add(a)
        if FileManager.default.fileExists(atPath: "/private/tmp/zap-review-shot.flag") {
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/zap-review-packs-xl\(UIDevice.current.userInterfaceIdiom == .pad ? "-ipad" : "").png"))
        }
        app.terminate()
    }
}
