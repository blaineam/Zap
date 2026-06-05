import XCTest

/// Drives the Zap app into each App Store screenshot scene and saves a
/// full-screen attachment. The capture script sets `ZAP_SCENE` per run; the
/// app reads the matching `-zapScene` default to deep-link into that screen.
final class ZapScreenshotUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureScene() throws {
        let scene = ProcessInfo.processInfo.environment["ZAP_SCENE"] ?? "menu"
        let app = XCUIApplication()
        app.launchArguments += ["-zapScene", scene]
        app.launch()
        // Give the scene a beat to settle (content load, animations).
        sleep(3)
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "zap-\(scene)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
