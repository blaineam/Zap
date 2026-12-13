import XCTest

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
            if write { try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/zap-review-\(name).png")) }
        }
        shot("packs")
        app.swipeUp()
        _ = app.descendants(matching: .any)["packs.playerWon"].waitForExistence(timeout: 5)
        shot("playerwon")
        app.terminate()
    }
}
