import XCTest

/// Settings sheet: audio toggles, content counts + offline refresh, Game
/// Center status, version, dismissal. Never taps Rate / external links.
final class SettingsTests: ZapUITestCase {

    private func openSettings() {
        tap(app.buttons["menu.settings"])
        waitForExists(app.buttons["settings.done"])
    }

    /// The Settings List is lazy and the iPad form sheet is short: swipe the
    /// list up until a row below the fold is on screen.
    @discardableResult
    private func reveal(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = element(id)
        let list = app.collectionViews.firstMatch
        var swipes = 0
        while !(e.exists && e.isHittable) && swipes < 16 {
            // A short held drag: a fling can carry a lazy row past the top before it is seen.
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
            swipes += 1
        }
        waitForExists(e, file: file, line: line)
        return e
    }

    func testShowsContentCountsStatusAndVersion() {
        launchToMenu(gameCenter: .signedOut)
        openSettings()
        XCTAssertEqual(reveal("settings.categoryCount").label, "3")
        XCTAssertEqual(reveal("settings.questionCount").label, "30")
        XCTAssertEqual(reveal("settings.gcStatus").label, "Signed out")
        let version = Bundle(for: Self.self).infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        waitForLabel(reveal("settings.version"), "Version \(version)")
    }

    func testSignedInStatus() {
        launchToMenu(gameCenter: .signedIn)
        waitForExists(app.buttons["menu.trophy"])
        openSettings()
        waitForLabel(reveal("settings.gcStatus"), "Signed in")
    }

    func testAudioTogglesFlipAndPersistAcrossReopen() {
        launchToMenu()
        openSettings()
        let sound = app.switches["settings.soundToggle"]
        let music = app.switches["settings.musicToggle"]
        // UI-test mode starts with audio off.
        waitForValue(sound, "0")
        waitForValue(music, "0")

        setToggle(sound, on: true)
        setToggle(music, on: true)

        // Done dismisses the sheet back to the menu.
        tap(app.buttons["settings.done"])
        waitForGone(app.buttons["settings.done"])
        XCTAssertTrue(app.buttons["menu.solo"].isHittable)
        openSettings()
        waitForValue(sound, "1")
        waitForValue(music, "1")

        // Back off again (keeps the simulator quiet).
        setToggle(sound, on: false)
        setToggle(music, on: false)
    }

    func testCheckForNewQuestionsIsUpToDateOffline() {
        launchToMenu()
        openSettings()
        reveal("settings.refresh")
        tap(app.buttons["settings.refresh"])
        waitForLabel(element("settings.refreshNote"), "You're up to date.")
        XCTAssertEqual(element("settings.questionCount").label, "30")
    }
}
