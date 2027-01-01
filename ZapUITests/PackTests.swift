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

    private let teamsports = "com.blainemiller.zap.pack.teamsports"

    /// Scrolls the paywall until the element sits clear of the buy panel.
    private func reveal(_ e: XCUIElement) {
        // Drag inside the sheet: on iPad a swipe on the whole app can miss the form sheet.
        let page = app.scrollViews["SuiteShowcasePage"].firstMatch
        for _ in 0..<14 {
            if e.exists && e.isHittable && !underPanel(e) { return }
            guard page.exists else { app.swipeUp(velocity: .slow); continue }
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    /// `isHittable` is also true for a card behind the buy panel, where a tap lands on a buy button.
    private func underPanel(_ e: XCUIElement) -> Bool {
        let panel = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'SuiteOffer.' OR identifier == 'SuiteShowcaseBuy'"))
            .allElementsBoundByIndex.map(\.frame)
        guard let top = panel.map(\.minY).min(), let left = panel.map(\.minX).min() else { return false }
        return e.frame.midX >= left && e.frame.midY >= top - 24
    }

    func testLockedCategoryOpensThePackSheetInsteadOfStarting() {
        launchToMenu(free: true)
        tap(app.buttons["menu.solo"])
        let sports = app.buttons["category.tile.ui-sports"]
        waitForExists(sports)
        XCTAssertEqual(sports.value as? String, "Locked")
        XCTAssertEqual(app.buttons["category.tile.ui-science"].value as? String, "", "free categories stay free")
        tap(sports)
        waitForExists(element("SuiteShowcaseHeadline"))
        XCTAssertFalse(element("game.round").exists, "a locked category must not start a game")
        // The tapped pack is the one offered, and the free pick is on the paywall.
        XCTAssertTrue(element("SuiteOffer.\(teamsports)").waitForExistence(timeout: 10))
        XCTAssertTrue(element("SuiteOffer.\(teamsports)").isSelected)
        XCTAssertTrue(element("SuiteShowcaseFreePick").exists)
        XCTAssertTrue(element("SuiteShowcaseRestore").exists)
        XCTAssertTrue(element("SuiteShowcaseTerms").exists, "Terms of Use link is required next to subscriptions")
        XCTAssertTrue(element("SuiteShowcasePrivacy").exists)
        XCTAssertTrue(element("SuiteRenewalLine").exists)
        reveal(element("SuiteBundle.playerwon"))
        XCTAssertTrue(element("SuiteBundle.playerwon").exists, "Player Won is offered")
        reveal(element("SuiteSupportNote"))
        XCTAssertTrue(element("SuiteSupportNote").exists, "the honest note")
        tap(app.buttons["SuiteShowcaseClose"])
        waitForGone(element("SuiteShowcaseHeadline"))
    }

    func testFreePickUnlocksThePackOnceAndTheTileStarts() {
        launchToMenu(free: true)
        tap(app.buttons["menu.solo"])
        tap(app.buttons["category.tile.ui-sports"])
        waitForExists(element("SuiteShowcaseHeadline"))
        tap(app.buttons["SuiteShowcaseFreePick"])
        // The system dialog lists its button twice, one inside the other.
        tap(app.buttons.matching(identifier: "SuiteShowcaseFreePickConfirm").firstMatch)
        waitForGone(element("SuiteShowcaseFreePickNote"))
        XCTAssertFalse(app.buttons["SuiteShowcaseFreePick"].exists)
        let pack = element("SuitePack.\(teamsports)")
        reveal(pack)
        XCTAssertTrue(pack.label.contains("Yours"), pack.label)
        XCTAssertFalse(pack.isEnabled)
        tap(app.buttons["SuiteShowcaseClose"])
        waitForGone(element("SuiteShowcaseHeadline"))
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
        waitForExists(element("SuiteShowcaseHeadline"))
        let pack = element("SuitePack.\(teamsports)")
        reveal(pack)
        XCTAssertTrue(pack.exists)
    }

    func testPlayOnlineLobbyLocksThePickAndNeverSelectsIt() {
        launchToMenu(gameCenter: .signedIn, free: true)
        tap(app.buttons["menu.online"])
        let sports = app.buttons["lobby.category.ui-sports"]
        waitForExists(sports)
        XCTAssertEqual(sports.value as? String, "locked")
        tap(sports)
        waitForExists(element("SuiteShowcaseHeadline"))
        tap(app.buttons["SuiteShowcaseClose"])
        XCTAssertEqual(sports.value as? String, "locked", "tapping a locked category never selects it")
    }
}
