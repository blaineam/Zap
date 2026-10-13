import XCTest
import Combine
import GameKit
import ZapCore
@testable import Zap

@MainActor
final class FakeGCPlatform: GameCenterPlatform {
    var isAuthenticated = false
    var playerID = "p1"
    var displayName = "You"
    private(set) var registered: [GKLocalPlayerListener] = []
    func register(_ listener: GKLocalPlayerListener) { registered.append(listener) }
}

/// The turn-based (Game Center) game screen's view model, against a fake
/// `GKTurnBasedMatch` — no Game Center account or network involved.
@MainActor
final class OnlineGameViewModelTests: XCTestCase {

    private var td: TestDefaults!
    private var bag = Set<AnyCancellable>()
    private var recorded: [(PlayerSlot, Match)] = []

    override func setUp() async throws { td = TestDefaults(); recorded = [] }
    override func tearDown() async throws { td.tearDown(); bag.removeAll() }

    private func gkMatch(id: String = "gk-1") -> FakeGKTurnMatch {
        FakeGKTurnMatch(id: id, participants: [
            FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You")),
            FakeGKParticipant(player: FakeGKPlayer(id: "p2", name: "Challenger")),
        ])
    }

    private func makeVM(_ match: Match, gk: FakeGKTurnMatch? = nil) -> (OnlineGameViewModel, FakeGKTurnMatch, TurnEventHandler) {
        let fake = gk ?? gkMatch()
        let handler = TurnEventHandler(ledger: ProcessedMatchLedger(defaults: td.defaults),
                                       localPlayerID: { "p1" },
                                       recordResult: { [unowned self] slot, m in self.recorded.append((slot, m)) })
        let vm = OnlineGameViewModel(match: match, gkMatch: fake, bank: Fixtures.bank(["science"]),
                                     gameCenter: GameCenterManager(platform: FakeGCPlatform()),
                                     turnEvents: handler, localPlayerId: "p1")
        return (vm, fake, handler)
    }

    private func wait(for vm: OnlineGameViewModel, until predicate: @escaping (OnlineGameViewModel.Phase) -> Bool, timeout: TimeInterval = 8) async {
        if predicate(vm.phase) { return }
        let exp = expectation(description: "phase")
        exp.assertForOverFulfill = false
        vm.$phase.dropFirst().sink { if predicate($0) { exp.fulfill() } }.store(in: &bag)
        await fulfillment(of: [exp], timeout: timeout)
    }

    /// Let the fire-and-forget `endTurn` task run to completion.
    private func settle(_ until: () -> Bool) async {
        for _ in 0..<200 where !until() { await Task.yield() }
    }

    private func wrong(_ vm: OnlineGameViewModel) -> Int { ((vm.currentQuestion?.correctIndex ?? 0) + 1) % 4 }

    // MARK: Opening a match

    func testFreshMatchStartsAnsweringWithDerivedState() async {
        let (vm, gk, _) = makeVM(Fixtures.match(rounds: 2))
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.localSlot, .one)
        XCTAssertEqual(vm.localRound, 0)
        XCTAssertNotNil(vm.currentQuestion)
        XCTAssertEqual(vm.questions.count, 2)
        XCTAssertEqual(vm.matchID, gk.matchID)
        XCTAssertEqual(vm.localScore, 0)
        XCTAssertEqual(vm.opponentScore, 0)
        XCTAssertEqual(vm.opponentName, Player.shownName("Challenger"))
        XCTAssertFalse(vm.isRevealing)
        _ = vm.localColor
    }

    func testAlreadyAnsweredEverythingWaitsForTheOpponent() async {
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(true, pts: 3), by: .one)
        let (vm, _, _) = makeVM(m)
        XCTAssertEqual(vm.phase, .waitingForOpponent)
        XCTAssertNil(vm.currentQuestion)
        XCTAssertEqual(vm.localScore, 3)
    }

    func testOpeningACompletedMatchFinishesAndRecordsOnce() async {
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(true, pts: 3), by: .one)
        m.recordAnswer(Fixtures.answer(false), by: .two)
        let (vm, gk, handler) = makeVM(m)
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded.first?.0, .one)
        XCTAssertFalse(handler.recordCompletionIfNeeded(handle: gk, match: m), "Ledger blocks a second count")
    }

    // MARK: Remote updates

    func testRemoteUpdateWhileWaitingAdoptsOpponentsTurn() async {
        var mine = Fixtures.match(rounds: 1)
        mine.recordAnswer(Fixtures.answer(true, pts: 3), by: .one)
        let (vm, gk, _) = makeVM(mine)
        XCTAssertEqual(vm.phase, .waitingForOpponent)

        var remote = mine
        remote.recordAnswer(Fixtures.answer(false), by: .two)

        // A different Game Center match is ignored.
        vm.applyRemoteUpdate(remote, gkMatch: gkMatch(id: "other"))
        XCTAssertEqual(vm.phase, .waitingForOpponent)

        vm.applyRemoteUpdate(remote, gkMatch: gk)
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertEqual(vm.match, remote)
        XCTAssertEqual(recorded.count, 1)
    }

    func testRemoteUpdateMidTurnIsIgnored() async {
        let (vm, gk, _) = makeVM(Fixtures.match(rounds: 2))
        var remote = Fixtures.match(rounds: 2)
        remote.recordAnswer(Fixtures.answer(false), by: .two)
        let before = vm.match
        vm.applyRemoteUpdate(remote, gkMatch: gk)
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.match, before, "Local answers Game Center hasn't seen must not be overwritten")
    }

    // MARK: Taking a turn

    func testCorrectAnswerDrawsThenBanksAndHandsTheTurnOver() async {
        let (vm, gk, _) = makeVM(Fixtures.match(rounds: 1))
        let q = vm.currentQuestion!
        vm.answer(index: q.correctIndex)
        XCTAssertTrue(vm.isRevealing)
        XCTAssertEqual(vm.selectedIndex, q.correctIndex)
        vm.answer(index: 0)   // ignored while revealing
        await wait(for: vm) { if case .drawing = $0 { return true } else { return false } }
        guard case .drawing(let grid) = vm.phase else { return XCTFail("\(vm.phase)") }

        vm.completeDraw(slots: [2, 5], busted: false, pot: 9)
        XCTAssertEqual(vm.phase, .waitingForOpponent)
        XCTAssertEqual(vm.localScore, 9)
        XCTAssertEqual(vm.match.currentResponder, .two, "Opponent is next to answer")
        let saved = vm.match.answersByPlayer[.one]?.first
        XCTAssertEqual(saved?.drawSeed, grid.seed)
        XCTAssertEqual(saved?.drawnSlots, [2, 5])
        await settle { !gk.endedTurns.isEmpty }
        XCTAssertEqual(gk.endedTurns.count, 1)
        // (Who counts as "next" is filtered against GKLocalPlayer.local, which is signed out here.)
        XCTAssertTrue(gk.endedTurns.first?.next.contains { $0.player?.gamePlayerID == "p2" } ?? false)
        XCTAssertTrue(gk.endedMatches.isEmpty)
        // A second completion is a no-op.
        vm.completeDraw(slots: [1], busted: true, pot: 99)
        XCTAssertEqual(vm.localScore, 9)
    }

    func testWrongAnswerMovesStraightOnToTheNextQuestion() async {
        let (vm, _, _) = makeVM(Fixtures.match(rounds: 2))
        vm.answer(index: wrong(vm))
        await wait(for: vm) { $0 == .answering }
        XCTAssertEqual(vm.localRound, 1, "Round advanced")
        XCTAssertEqual(vm.localScore, 0)
        XCTAssertEqual(vm.match.answersByPlayer[.one]?.first?.correct, false)
    }

    func testTimeoutCountsAsWrongWithNoSelection() async {
        let (vm, _, _) = makeVM(Fixtures.match(rounds: 2))
        vm.answer(index: -1)
        XCTAssertNil(vm.selectedIndex)
        await wait(for: vm) { $0 == .answering }
        XCTAssertEqual(vm.localRound, 1)
    }

    func testFinishingTheMatchEndsItAndRecordsTheResult() async {
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(false), by: .two)
        let (vm, gk, _) = makeVM(m)
        XCTAssertEqual(vm.phase, .answering)
        vm.answer(index: wrong(vm))
        await wait(for: vm) { $0 == .finished }
        await settle { !gk.endedMatches.isEmpty && !self.recorded.isEmpty }
        XCTAssertEqual(gk.endedMatches.count, 1)
        XCTAssertTrue(gk.endedTurns.isEmpty)
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded.first?.1.outcome, .tied)
    }

    func testTickerCountsDown() async {
        let (vm, _, _) = makeVM(Fixtures.match(rounds: 1))
        let start = vm.timeRemaining
        let exp = expectation(description: "tick")
        vm.$timeRemaining.dropFirst().sink { if $0 < start { exp.fulfill() } }.store(in: &bag)
        await fulfillment(of: [exp], timeout: 5)
    }
}
