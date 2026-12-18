import XCTest

/// Optional category packs on a fixture catalog: one pack ("teamsports") locks
/// `ui-sports`; the other two fixture categories are free. The default hermetic
/// app is unlocked; `free: true` shows the free app.
final class PackTests: ZapUITestCase {

    func testHermeticAppIsUnlocked() {
        launchToMenu()
        tap(app.buttons["menu.solo"])
        let sports = app.buttons["category.tile.ui-sports"]
        waitForExists(sports)
        XCTAssertEqual(sports.value as? String, "")
    }

    func testLockedCategoryOpensThePackSheetInsteadOfStarting() {
        launchToMenu(free: true)
        tap(app.buttons["menu.solo"])
        let sports = app.buttons["category.tile.ui-sports"]
        waitForExists(sports)
        XCTAssertEqual(sports.value as? String, "Locked")
        XCTAssertEqual(app.buttons["category.tile.ui-science"].value as? String, "", "free categories stay free")
        tap(sports)
        waitForExists(element("packs.title"))
        XCTAssertFalse(element("game.round").exists, "a locked category must not start a game")
        // The honest note and the free pick are on the paywall.
        XCTAssertTrue(element("packs.supportNote").exists)
        XCTAssertTrue(element("packs.freePickBanner").exists)
        XCTAssertTrue(element("packs.playerWon").exists)
        XCTAssertTrue(element("packs.terms").exists, "Terms of Use link is required next to subscriptions")
        XCTAssertTrue(element("packs.privacy").exists)
        // UI-test mode has no store products: the offer must say so and offer a retry, never an empty card.
        XCTAssertTrue(element("packs.playerWon.unavailable").exists, "prices-unavailable message")
        XCTAssertTrue(element("packs.playerWon.retry").exists, "retry button")
        tap(app.buttons["packs.done"])
        waitForGone(element("packs.title"))
    }

    func testFreePickUnlocksThePackOnceAndTheTileStarts() {
        launchToMenu(free: true)
        tap(app.buttons["menu.solo"])
        tap(app.buttons["category.tile.ui-sports"])
        waitForExists(element("packs.title"))
        tap(app.buttons["packs.free.teamsports"])
        tap(app.alerts.buttons["Choose"])
        waitForExists(element("packs.unlocked.teamsports"))
        XCTAssertFalse(app.buttons["packs.free.teamsports"].exists)
        tap(app.buttons["packs.done"])
        waitForGone(element("packs.title"))
        XCTAssertEqual(app.buttons["category.tile.ui-sports"].value as? String, "")
        tap(app.buttons["category.tile.ui-sports"])
        waitForRound(1)
    }

    func testSettingsOpensThePackSheet() {
        launchToMenu(free: true)
        tap(app.buttons["menu.settings"])
        let row = app.buttons["settings.packs"]
        waitForExists(row)
        tap(row)
        waitForExists(element("packs.title"))
        XCTAssertTrue(element("packs.card.teamsports").exists)
    }

    func testPlayOnlineLobbyLocksThePickAndNeverSelectsIt() {
        launchToMenu(gameCenter: .signedIn, free: true)
        tap(app.buttons["menu.online"])
        let sports = app.buttons["lobby.category.ui-sports"]
        waitForExists(sports)
        XCTAssertEqual(sports.value as? String, "locked")
        tap(sports)
        waitForExists(element("packs.title"))
        tap(app.buttons["packs.done"])
        XCTAssertEqual(sports.value as? String, "locked", "tapping a locked category never selects it")
    }
}
