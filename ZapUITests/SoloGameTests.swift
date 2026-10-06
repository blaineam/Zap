import XCTest

/// Solo playfield: question layout, answer reveal, the press-your-luck card
/// phase (safe flip + lock, Zap bust, skip) and quitting.
final class SoloGameTests: ZapUITestCase {

    func testPlayfieldLayout() {
        launchToMenu()
        startGame(category: "ui-science")
        let timer = element("game.timer")
        waitForExists(timer)
        let seconds = Int(timer.label) ?? -1
        XCTAssertTrue((1...15).contains(seconds), "timer shows '\(timer.label)'")
        XCTAssertEqual(element("game.score.one").label, "0")
        XCTAssertEqual(element("game.name.one").label, "You")
        XCTAssertFalse(element("game.score.two").exists, "solo shows one score chip")
        let question = element("game.question").label
        XCTAssertTrue(question.hasPrefix("UI Science question "), "question '\(question)'")
        let answers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.answer.'"))
        XCTAssertEqual(answers.count, 4)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.answer.' AND label BEGINSWITH 'Right '")).count, 1)
        XCTAssertTrue(app.buttons["game.quit"].isHittable)
    }

    func testWrongAnswerRevealsAndAdvancesWithoutDraw() {
        launchToMenu(reveals: .slow)
        startGame()
        let wrong = wrongAnswer
        let wrongID = wrong.identifier
        let rightID = rightAnswer.identifier
        tap(wrong)
        // Reveal: the pick is marked wrong, the right answer correct.
        waitForValue(app.buttons[wrongID], "wrong")
        XCTAssertEqual(app.buttons[rightID].value as? String, "correct")
        XCTAssertFalse(app.buttons[rightID].isEnabled, "answers lock during the reveal")
        XCTAssertFalse(app.buttons["draw.lock"].exists, "no draw for a wrong answer")
        // Then straight on to round 2 with nothing scored.
        waitForRound(2)
        XCTAssertEqual(element("game.score.one").label, "0")
    }

    func testCorrectAnswerFlipSafeCardAndLock() {
        launchToMenu()
        startGame()
        answerRightIntoDraw()
        XCTAssertEqual(element("draw.headline").label, "Press your luck")
        XCTAssertEqual(element("draw.pot").label, "0")
        let (slot, value) = firstSafeSlot(round: 1)
        let card = app.buttons["draw.card.\(slot)"]
        XCTAssertEqual(card.value as? String, "hidden")
        tap(card)
        waitForValue(card, "+\(value)")
        waitForLabel(element("draw.pot"), "\(value)")
        waitForLabel(app.buttons["draw.lock"], "Lock \(value)")
        tap(app.buttons["draw.lock"])
        waitForRound(2)
        waitForLabel(element("game.score.one"), "\(value)")
    }

    func testZapCardBustsTheRound() {
        launchToMenu(reveals: .slow)
        startGame()
        answerRightIntoDraw()
        // Bank a safe card first so the bust visibly wipes a non-zero pot.
        let (safe, value) = firstSafeSlot(round: 1)
        tap(app.buttons["draw.card.\(safe)"])
        waitForLabel(element("draw.pot"), "\(value)")
        let zap = app.buttons["draw.card.\(firstZapSlot(round: 1))"]
        tap(zap)
        waitForLabel(element("draw.headline"), "ZAPPED!")
        XCTAssertEqual(zap.value as? String, "zap")
        XCTAssertEqual(element("draw.pot").label, "0")
        XCTAssertFalse(app.buttons["draw.lock"].exists, "no lock after a bust")
        waitForRound(2)
        XCTAssertEqual(element("game.score.one").label, "0")
    }

    func testSkipBanksNothing() {
        launchToMenu()
        startGame()
        answerRightIntoDraw()
        tap(app.buttons["draw.lock"])
        waitForRound(2)
        XCTAssertEqual(element("game.score.one").label, "0")
    }

    func testQuitReturnsToMenu() {
        launchToMenu()
        startGame()
        tap(app.buttons["game.quit"])
        assertMenuShown()
        XCTAssertFalse(element("game.round").exists)
    }
}
