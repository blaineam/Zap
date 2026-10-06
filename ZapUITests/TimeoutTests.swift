import XCTest

/// The answer clock (15s real time — the one slow test in the suite).
final class TimeoutTests: ZapUITestCase {

    func testUnansweredQuestionTimesOutWithNoPoints() {
        launchToMenu()
        startGame()
        let start = Int(element("game.timer").label) ?? 0
        XCTAssertGreaterThan(start, 10, "fresh question starts near 15s")
        // No tap: the timer runs out, reveals, and moves on unscored.
        waitUntil(element("game.round"), "label == %@", args: ["Round 2 / 7"], timeout: 40,
                  what: "round 2 after the timeout", file: #filePath, line: #line)
        waitForEnabled(rightAnswer)
        XCTAssertEqual(element("game.score.one").label, "0")
    }
}
