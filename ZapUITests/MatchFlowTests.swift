import XCTest

/// Whole matches: solo to the results screen + Play Again, and a Pass N' Play
/// match through the handoff to a winner + Main Menu. Reveals are shortened
/// (`.fast`) — the reveal itself is asserted in SoloGameTests.
final class MatchFlowTests: ZapUITestCase {

    func testSoloMatchToResultsAndPlayAgain() {
        launchToMenu(reveals: .fast)
        startGame(category: "ui-history")
        for round in 1...7 {
            waitForRound(round)
            answerRightIntoDraw()
            tap(app.buttons["draw.lock"])   // "Skip"
        }
        waitForLabel(element("results.correctCount"), "7 of 7 correct")
        XCTAssertEqual(element("results.soloScore").label, "0")
        XCTAssertEqual(element("results.title").label, "Game Over")

        tap(app.buttons["results.playAgain"])
        waitForRound(1)
        XCTAssertEqual(element("game.score.one").label, "0")
        XCTAssertFalse(element("results.title").exists)
    }

    func testPassAndPlayHandoffAndWinner() {
        launchToMenu(reveals: .fast)
        startGame(mode: "menu.passAndPlay", category: "ui-sports")
        XCTAssertEqual(element("game.name.one").label, "You")
        XCTAssertEqual(element("game.name.two").label, "Challenger")
        XCTAssertEqual(element("game.score.two").label, "0")

        // Player one: bank one safe card in round 1, miss the rest.
        answerRightIntoDraw()
        let (slot, value) = firstSafeSlot(round: 1)
        tap(app.buttons["draw.card.\(slot)"])
        waitForLabel(app.buttons["draw.lock"], "Lock \(value)")
        tap(app.buttons["draw.lock"])
        for round in 2...7 {
            waitForRound(round)
            answerWrong()
        }

        waitForLabel(element("handoff.title"), "Pass to Challenger")
        XCTAssertEqual(element("game.score.one").exists, false, "handoff hides the board")
        tap(app.buttons["handoff.ready"])
        // Player two plays their own seven rounds from round 1.
        waitForRound(1)
        XCTAssertEqual(element("game.score.one").label, "\(value)")
        for round in 1...7 {
            waitForRound(round)
            answerWrong()
        }

        waitForLabel(element("results.title"), "You Wins!")
        XCTAssertEqual(element("results.name.one").label, "You")
        XCTAssertEqual(element("results.score.one").label, "\(value)")
        XCTAssertEqual(element("results.name.two").label, "Challenger")
        XCTAssertEqual(element("results.score.two").label, "0")

        tap(app.buttons["results.menu"])
        assertMenuShown()
    }
}
