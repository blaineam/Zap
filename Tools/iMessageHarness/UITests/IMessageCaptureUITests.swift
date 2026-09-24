import XCTest

/// Opens the demo conversation in Messages and launches the Zap iMessage
/// app. The scene itself is chosen out-of-band: the capture script writes
/// `zapIMessageScreenshotMode` into the extension's defaults before each
/// run, and the extension renders that state on activation. The test then HOLDS
/// so the script can sample frames with `simctl io screenshot` (reliable
/// headless, unlike XCUIScreen attachments).
///
/// The simulator ships with two sample threads; we use +1 (888) 555-1212 (a
/// fictional 555 number, no PII). The other sample thread carries an
/// unknown-sender "Report Spam" banner, so never fall back to "first cell".
final class IMessageCaptureUITests: XCTestCase {

    private let extensionID = "com.blainemiller.zap.messages"
    private let demoThread = "+1 (888) 555-1212"

    func testOpenZapInMessages() throws {
        continueAfterFailure = true
        let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        messages.terminate()
        messages.launch()
        sleep(3)

        // A leftover New Message sheet (e.g. from an sms: URL) covers the list.
        let compose = messages.navigationBars["CKComposeChat"]
        if compose.exists { compose.buttons.element(boundBy: compose.buttons.count - 1).tap(); sleep(1) }

        let thread = messages.cells.matching(NSPredicate(format: "label BEGINSWITH %@", demoThread)).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10), "demo thread \(demoThread) not found")
        thread.tap()
        sleep(2)

        let appCell = messages.descendants(matching: .any).matching(NSPredicate(
            format: "identifier CONTAINS %@", extensionID)).firstMatch
        // The "+" button has no identifier and a LOCALIZED label ("add",
        // "Hinzufügen", …) — take the entry bar's first button instead.
        let plus = messages.descendants(matching: .any)
            .matching(identifier: "MessageEntryView").firstMatch
            .buttons.firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "apps (+) button not found")
        plus.tap()
        XCTAssertTrue(appCell.waitForExistence(timeout: 20), "Zap not listed in the Messages app menu")

        // The app menu is a scrolling list with third-party apps below the
        // built-ins. Scroll it by swiping a cell that is currently ON screen
        // (swiping an off-screen element's stale frame taps whatever sits
        // there — that once started an Audio message), then tap Zap
        // only once it is hittable.
        var scrolls = 0
        let screen = messages.windows.firstMatch.frame
        func onScreen() -> Bool {
            appCell.exists && screen.insetBy(dx: 0, dy: 40).contains(
                CGPoint(x: appCell.frame.midX, y: appCell.frame.midY))
        }
        while !onScreen() && scrolls < 5 {
            let visible = messages.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH 'com.apple.messages.MSMessageExtensionBalloonPlugin'"))
                .allElementsBoundByIndex.filter { $0.isHittable }
            guard let anchor = visible.dropFirst(visible.count / 2).first else { break }
            anchor.swipeUp(velocity: .slow)
            sleep(1)
            scrolls += 1
        }
        XCTAssertTrue(onScreen(), "Zap menu cell never scrolled on screen")
        if onScreen() {
            appCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // The capture script waits for this marker before sampling frames.
            print("ZAP-OPENED")
        }

        // Hold while the capture script samples the fully rendered frame.
        sleep(12)
        if ProcessInfo.processInfo.environment["DUMP_HIERARCHY"] == "1" {
            print("HIERARCHY-AFTER\n\(messages.debugDescription)")
        }
        sleep(28)
    }
}
