import XCTest

/// Main menu: content counts, mode buttons, Game Center affordances, easter egg.
final class MenuTests: ZapUITestCase {

    func testMenuShowsFixtureCountsAndEnabledModes() {
        launchToMenu()
        XCTAssertEqual(element("menu.title").label, "ZAP")
        for id in ["menu.solo", "menu.passAndPlay", "menu.online"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isEnabled, "\(id) should be enabled once the bank loads")
            // Fits without the scroll fallback on iPhone and iPad full screen.
            XCTAssertTrue(button.isHittable, "\(id) should be on screen without scrolling")
        }
        XCTAssertEqual(app.buttons["menu.solo"].label, "Solo Play")
        XCTAssertEqual(app.buttons["menu.passAndPlay"].label, "Pass N' Play")
        XCTAssertEqual(app.buttons["menu.online"].label, "Play Online")
        XCTAssertTrue(app.buttons["menu.settings"].isHittable)
        // Signed out (the default stub): no trophy, no player line.
        XCTAssertFalse(app.buttons["menu.trophy"].exists)
        XCTAssertFalse(element("menu.footer.gcName").exists)
    }

    func testSignedInShowsTrophyAndPlayerName() {
        launchToMenu(gameCenter: .signedIn)
        waitForExists(app.buttons["menu.trophy"])
        waitForLabel(element("menu.footer.gcName"), "Game Center: UI Tester")
    }

    func testTappingTheBoltKeepsTheMenu() {
        launchToMenu()
        let logo = element("menu.logo")
        waitForExists(logo)
        tap(logo)
        tap(logo)
        // The easter egg only fires lightning — no navigation, menu intact.
        XCTAssertTrue(app.buttons["menu.solo"].isHittable)
        XCTAssertEqual(element("menu.footer.counts").label, "3 categories · 30 questions")
    }
}
