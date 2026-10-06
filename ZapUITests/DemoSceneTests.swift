import XCTest
import ZapCore

/// The `-zapScene` deep links the App Store capture rig relies on.
final class DemoSceneTests: ZapUITestCase {

    func testCardDrawShowcase() {
        launch(scene: "draw")
        waitForLabel(element("showcase.round"), "Round 3 / 7")
        // The showcase pre-flips the first three safe cards of CardGrid(0xCAFE).
        let grid = CardGrid(seed: 0xCAFE)
        let shown = (0..<CardGrid.size).filter { !grid.card(at: $0).isZap }.prefix(3)
        let pot = shown.reduce(0) { $0 + grid.card(at: $1).value }
        waitForLabel(element("draw.pot"), "\(pot)")
        XCTAssertEqual(element("draw.headline").label, "Press your luck")
        XCTAssertEqual(app.buttons["draw.lock"].label, "Lock \(pot)")
    }

    func testResultsDemo() {
        launch(scene: "results")
        waitForLabel(element("results.title"), "Riley Wins!")
        XCTAssertEqual(element("results.name.one").label, "Riley")
        XCTAssertEqual(element("results.score.one").label, "14")
        XCTAssertEqual(element("results.name.two").label, "Casey")
        XCTAssertEqual(element("results.score.two").label, "9")
        tap(app.buttons["results.menu"])
        assertMenuShown()
    }

    func testGameSceneUsesFixedSeed() {
        launch(scene: "game")
        waitForRound(1)
        // Scene "game" opens the first category (alphabetical) in solo.
        XCTAssertTrue(element("game.question").label.hasPrefix("UI History question "))
        XCTAssertFalse(element("game.score.two").exists)
    }

    func testCategoryAndOnlineScenes() {
        launch(scene: "category")
        waitForLabel(element("category.title"), "Solo Play")
        app.terminate()

        launch(scene: "online")
        waitForExists(element("lobby.signedOut"))
    }
}
