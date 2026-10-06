import XCTest

/// Play Online lobby with a stub Game Center player. Never taps Quick Match /
/// Invite / Find a Match — those hand off to real GameKit.
final class LobbyTests: ZapUITestCase {

    func testSignedOutPromptsSignInAndTryAgainStaysPut() {
        launchToMenu(gameCenter: .signedOut)
        tap(app.buttons["menu.online"])
        waitForLabel(element("lobby.signedOut"), "Sign into Game Center in Settings to challenge friends.")
        XCTAssertFalse(element("lobby.modePicker").exists)
        // Try Again re-checks the (stub) player: still signed out, no system sheet.
        tap(app.buttons["lobby.tryAgain"])
        waitForExists(element("lobby.signedOut"))
        XCTAssertFalse(element("lobby.modePicker").exists)
        tap(app.buttons["lobby.back"])
        assertMenuShown()
    }

    func testSignedInLiveAndTurnBasedModes() {
        launchToMenu(gameCenter: .signedIn)
        waitForExists(app.buttons["menu.trophy"])
        tap(app.buttons["menu.online"])
        let picker = app.segmentedControls["lobby.modePicker"]
        waitForExists(picker)
        XCTAssertTrue(picker.buttons["Live"].isSelected)
        XCTAssertEqual(element("lobby.explainer").label, "Both players answer the same question live, racing the clock.")
        let quick = app.buttons["lobby.quickMatch"], invite = app.buttons["lobby.invite"]
        waitForExists(quick)
        XCTAssertFalse(quick.isEnabled, "needs a category first")
        XCTAssertFalse(invite.isEnabled, "needs a category first")
        XCTAssertFalse(element("lobby.signedOut").exists)

        let science = app.buttons["lobby.category.ui-science"]
        XCTAssertEqual(science.value as? String, "")
        tap(science)
        waitForValue(science, "selected")
        XCTAssertEqual(app.buttons["lobby.category.ui-history"].value as? String, "")
        waitForEnabled(quick)
        XCTAssertTrue(invite.isEnabled)

        tap(picker.buttons["Turn-Based"])
        let find = app.buttons["lobby.findMatch"]
        waitForEnabled(find)
        XCTAssertFalse(quick.exists)
        XCTAssertEqual(element("lobby.explainer").label, "Take turns at your own pace — answer your set, then pass.")
        XCTAssertEqual(science.value as? String, "selected", "selection survives the mode switch")

        tap(app.buttons["lobby.back"])
        assertMenuShown()
    }
}
