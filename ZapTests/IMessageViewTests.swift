import XCTest
import SwiftUI
import ZapCore
@testable import Zap

private final class Taps {
    var created: [String] = []
    var turns: [(Match, PlayerSlot)] = []
    var sent: [Match] = []
    var rematches: [Match] = []
}

@MainActor
final class IMessageLandingViewTests: XCTestCase {
    private let cats = [
        TriviaCategory(id: "science", title: "Science", symbol: "atom", accentHex: "1FB6FF"),
        TriviaCategory(id: "music", title: "Music", symbol: "music.note", accentHex: "BF5AF2"),
    ]

    private func host(_ state: IMessageLandingView.State, _ taps: Taps = Taps()) -> HostedView<IMessageLandingView> {
        HostedView(IMessageLandingView(
            state: state, categories: cats,
            onCreate: { taps.created.append($0) },
            onTakeTurn: { taps.turns.append(($0, $1)) },
            onSendTurn: { taps.sent.append($0) },
            onRematch: { taps.rematches.append($0) }))
    }

    private func match(rounds: Int = 3, answers: Int = 0) -> Match {
        var m = Fixtures.match(rounds: rounds)
        for i in 0..<answers {
            m.recordAnswer(Fixtures.answer(true, pts: 2, round: i / 2), by: i % 2 == 0 ? .one : .two)
        }
        return m
    }

    func testNewChallengeListsEveryCategoryAndCreatesOnTap() {
        let taps = Taps()
        let h = host(.newChallenge, taps)
        XCTAssertTrue(h.hasLabel(containing: "Challenge a friend"))
        XCTAssertTrue(h.hasLabel(containing: "Science"))
        XCTAssertTrue(h.hasLabel(containing: "Music"))
        let science = h.elements.first { ($0.accessibilityLabel ?? "").contains("Science") && $0.isAccessibilityElement }
        XCTAssertTrue(science?.accessibilityActivate() ?? false)
        XCTAssertEqual(taps.created, ["science"])
    }

    func testTakeTurnShowsProgressAndStartsTheTurn() {
        let taps = Taps()
        let m = match(rounds: 3, answers: 1)   // slot two is up, has answered nothing
        let h = host(.takeTurn(m, .two), taps)
        XCTAssertTrue(h.hasLabel(containing: "Your turn!"))
        XCTAssertTrue(h.hasLabel(containing: "Question 1 of 3"))
        XCTAssertTrue(h.hasLabel(containing: "You 0 – 2"), "Shows the viewer's own score first")
        XCTAssertTrue(h.tap(label: "Answer Question 1"))
        XCTAssertEqual(taps.turns.count, 1)
        XCTAssertEqual(taps.turns.first?.1, .two)
    }

    func testTakeTurnQuestionNumberIsCappedAtTotalRounds() {
        let m = match(rounds: 1, answers: 1)   // slot one already answered everything
        let h = host(.takeTurn(m, .one))
        XCTAssertTrue(h.hasLabel(containing: "Question 1 of 1"))
    }

    func testSendTurnOffersSendNotReplay() {
        let taps = Taps()
        let m = match(answers: 1)
        let h = host(.sendTurn(m), taps)
        XCTAssertTrue(h.hasLabel(containing: "Send your turn"))
        XCTAssertTrue(h.tap(label: "Send My Turn"))
        XCTAssertEqual(taps.sent, [m])
        XCTAssertTrue(taps.turns.isEmpty)
    }

    func testSendTurnForAFinishedMatchSendsTheResult() {
        let taps = Taps()
        let m = match(rounds: 1, answers: 2)
        XCTAssertTrue(m.isComplete)
        let h = host(.sendTurn(m), taps)
        XCTAssertTrue(h.hasLabel(containing: "Send the final result"))
        XCTAssertTrue(h.tap(label: "Send Result"))
        XCTAssertEqual(taps.sent, [m])
    }

    func testWaitingShowsTheSentConfirmation() {
        let h = host(.waiting(match(answers: 2)))
        XCTAssertTrue(h.hasLabel(containing: "Turn sent!"))
        XCTAssertTrue(h.hasLabel(containing: "Waiting for your friend"))
    }

    func testCompleteShowsResultAndRematch() {
        let taps = Taps()
        let m = match(rounds: 1, answers: 2)
        let h = host(.complete(m), taps)
        XCTAssertTrue(h.tap(label: "Rematch"))
        XCTAssertEqual(taps.rematches, [m])
    }

    func testWatchOpponentReplaysTheirDrawThenLetsYouPlay() {
        let taps = Taps()
        var m = Fixtures.match(rounds: 3)
        let grid = CardGrid(seed: m.gridSeed(round: 0))
        let safe = (0..<CardGrid.size).filter { !grid.card(at: $0).isZap }.prefix(2).map { $0 }
        m.recordAnswer(Fixtures.answer(true, pts: 3, round: 0, draw: (grid.seed, safe)), by: .one)
        let h = host(.watchOpponent(m, .two, .one), taps)
        XCTAssertTrue(h.hasLabel(containing: "Challenger") || h.hasLabel(containing: "You"))
        XCTAssertTrue(h.tap(label: "Play My Turn"))
        XCTAssertEqual(taps.turns.first?.1, .two)
        // The replay reveals the flipped cards; the pot is the sum of their values.
        let pot = safe.reduce(0) { $0 + grid.card(at: $1).value }
        waitUntil("replayed pot \(pot)") { h.hasLabel("\(pot)") }
    }

    func testWatchOpponentWithNoRecordedDrawStillRenders() {
        let m = Fixtures.match(rounds: 3)
        let h = host(.watchOpponent(m, .one, .two))
        XCTAssertTrue(h.hasLabel("Play My Turn"))
    }
}

@MainActor
final class InMessageTurnModelTests: XCTestCase {
    private var td: TestDefaults!
    override func setUp() { td = TestDefaults(); IMessageMatchBridge.defaultsOverride = td.defaults }
    override func tearDown() { IMessageMatchBridge.defaultsOverride = nil; td.tearDown() }

    private let bank = Fixtures.bank(["science"], count: 20)

    private func model(match: Match = Fixtures.match(rounds: 3), slot: PlayerSlot = .one,
                       draw: Bool = false, onComplete: @escaping (Match) -> Void = { _ in }) -> InMessageTurnModel {
        InMessageTurnModel(match: match, bank: bank, localSlot: slot, screenshotDraw: draw, onComplete: onComplete)
    }

    func testStartsOnTheFirstQuestionOfTheSeededOrder() {
        let m = Fixtures.match(rounds: 3)
        let model = model(match: m)
        XCTAssertEqual(model.phase, .answering)
        XCTAssertEqual(model.round, 0)
        XCTAssertEqual(model.questions, bank.matchQuestions(categoryID: "science", seed: m.rangeSeed, count: 3),
                       "Both players derive the same questions from the shared seed")
        XCTAssertEqual(model.currentQuestion, model.questions.first)
        XCTAssertEqual(model.localScore, 0)
        XCTAssertEqual(model.gridSeed, m.gridSeed(round: 0))
        XCTAssertNil(model.previewSlots)
    }

    func testAccentFollowsTheLocalPlayersColour() {
        var m = Fixtures.match(rounds: 3)
        m.player2.colorHex = "1FB6FF"
        XCTAssertEqual(model(match: m, slot: .two).accent, Color(hex: "1FB6FF"))
    }

    func testAMatchWhereYouAlreadyAnsweredEverythingIsDone() {
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(true, pts: 1, round: 0), by: .one)
        let model = model(match: m)
        XCTAssertEqual(model.phase, .done)
        XCTAssertNil(model.currentQuestion)
        model.answer(0)   // ignored
        XCTAssertEqual(model.phase, .done)
    }

    func testWrongAnswerEndsTheTurnWithNoPointsAndNoDraw() {
        let done = expectation(description: "turn committed")
        var result: Match?
        let model = model { result = $0; done.fulfill() }
        let q = model.currentQuestion!
        let wrong = (q.correctIndex + 1) % 4
        model.answer(wrong)
        XCTAssertEqual(model.phase, .revealing(false))
        XCTAssertEqual(model.selectedIndex, wrong)
        model.answer(q.correctIndex)   // second tap while revealing is ignored
        XCTAssertEqual(model.selectedIndex, wrong)
        wait(for: [done], timeout: 5)

        let committed = try! XCTUnwrap(result)
        let a = try! XCTUnwrap(committed.answersByPlayer[.one]?.first)
        XCTAssertFalse(a.correct)
        XCTAssertEqual(a.chosenIndex, wrong)
        XCTAssertEqual(a.pointsAwarded, 0)
        XCTAssertNil(a.drawSeed)
        XCTAssertEqual(a.questionID, q.id)
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.match, committed)
    }

    func testCorrectAnswerEarnsADrawThenLocksTheBankedPot() {
        var result: Match?
        let m = Fixtures.match(rounds: 3)
        let model = model(match: m) { result = $0 }
        let q = model.currentQuestion!
        model.answer(q.correctIndex)
        XCTAssertEqual(model.phase, .revealing(true))
        let grid = CardGrid(seed: m.gridSeed(round: 0))
        waitUntil("draw phase") { model.phase == .drawing(grid) }

        let safe = (0..<CardGrid.size).filter { !grid.card(at: $0).isZap }.prefix(2).map { $0 }
        let pot = safe.reduce(0) { $0 + grid.card(at: $1).value }
        model.completeDraw(slots: safe, busted: false, pot: pot)

        let a = try! XCTUnwrap(result?.answersByPlayer[.one]?.first)
        XCTAssertTrue(a.correct)
        XCTAssertEqual(a.pointsAwarded, pot)
        XCTAssertEqual(a.drawSeed, grid.seed)
        XCTAssertEqual(a.drawnSlots, safe)
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.localScore, pot)
        // The commit is persisted immediately so the turn cannot be replayed.
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(m).totalAnswers, 1)
        // A second completion is ignored.
        model.completeDraw(slots: [], busted: false, pot: 99)
        XCTAssertEqual(model.localScore, pot)
    }

    func testCompleteDrawIsIgnoredOutsideTheDrawPhase() {
        var calls = 0
        let model = model { _ in calls += 1 }
        model.completeDraw(slots: [0], busted: false, pot: 3)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.phase, .answering)
    }

    func testScreenshotDrawOpensOnAPartlyFlippedBoard() {
        let m = Fixtures.match(rounds: 3)
        let model = model(match: m, draw: true)
        let grid = CardGrid(seed: m.gridSeed(round: 0))
        XCTAssertEqual(model.phase, .drawing(grid))
        let preview = try! XCTUnwrap(model.previewSlots)
        XCTAssertEqual(preview.count, 2)
        XCTAssertTrue(preview.allSatisfy { !grid.card(at: $0).isZap })
    }

    func testSecondPlayerUsesTheirOwnRound() {
        var m = Fixtures.match(rounds: 3)
        m.recordAnswer(Fixtures.answer(true, pts: 1, round: 0), by: .one)
        let model = model(match: m, slot: .two)
        XCTAssertEqual(model.round, 0)
        XCTAssertEqual(model.currentQuestion, model.questions[0])
        XCTAssertEqual(model.gridSeed, m.gridSeed(round: 0))
    }
}

@MainActor
final class InMessageTriviaViewTests: XCTestCase {
    private var td: TestDefaults!
    override func setUp() { td = TestDefaults(); IMessageMatchBridge.defaultsOverride = td.defaults }
    override func tearDown() { IMessageMatchBridge.defaultsOverride = nil; td.tearDown() }

    private let bank = Fixtures.bank(["science"], count: 20)
    private func question(_ m: Match) -> Question { bank.matchQuestions(categoryID: "science", seed: m.rangeSeed, count: m.totalRounds)[0] }

    func testShowsQuestionHeaderAndFourTiles() {
        let m = Fixtures.match(rounds: 3)
        let q = question(m)
        let h = HostedView(InMessageTriviaView(match: m, bank: bank, localSlot: .one) { _ in })
        XCTAssertTrue(h.hasLabel(q.prompt))
        for a in q.answers { XCTAssertTrue(h.hasLabel(a), a) }
        XCTAssertTrue(h.hasLabel(containing: "Question 1/3"))
    }

    func testWrongTileMarksRevealAndHandsTheMatchBack() {
        let m = Fixtures.match(rounds: 3)
        let q = question(m)
        var result: Match?
        let h = HostedView(InMessageTriviaView(match: m, bank: bank, localSlot: .one) { result = $0 })
        let wrong = q.answers[(q.correctIndex + 1) % 4]
        XCTAssertTrue(h.tap(label: wrong))
        waitUntil("turn completes") { result != nil }
        XCTAssertEqual(result?.answersByPlayer[.one]?.first?.correct, false)
        XCTAssertEqual(result?.score(for: .one), 0)
    }

    func testCorrectTileLeadsToTheDrawAndSkipBanksNothing() {
        let m = Fixtures.match(rounds: 3)
        let q = question(m)
        var result: Match?
        let h = HostedView(InMessageTriviaView(match: m, bank: bank, localSlot: .one) { result = $0 })
        XCTAssertTrue(h.tap(label: q.answers[q.correctIndex]))
        waitUntil("draw phase shows Press your luck") { h.hasLabel("Press your luck") }
        XCTAssertFalse(h.hasLabel(q.prompt), "The question is replaced by the card grid")
        XCTAssertTrue(h.tap(identifier: "draw.lock"))
        waitUntil("turn completes") { result != nil }
        let a = result?.answersByPlayer[.one]?.first
        XCTAssertEqual(a?.correct, true)
        XCTAssertEqual(a?.pointsAwarded, 0)
        XCTAssertEqual(a?.drawnSlots, [])
    }

    func testScreenshotDrawStartsInTheDrawPhase() {
        let m = IMessageScreenshotStub.syntheticFreshMatch()
        let h = HostedView(InMessageTriviaView(match: m, bank: bank, localSlot: .one, screenshotDraw: true) { _ in })
        XCTAssertTrue(h.hasLabel("Press your luck"))
    }
}
