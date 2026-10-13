import XCTest
import Combine
import GameKit
import ZapCore
@testable import Zap

/// Drives `RealtimeGameViewModel` end to end through a fake `GKMatch`: the
/// handshake, category agreement, the answer race, the draw hand-off, results,
/// rematch and disconnects. Nothing here reaches Game Center.
@MainActor
final class RealtimeGameViewModelTests: XCTestCase {

    private var bag = Set<AnyCancellable>()
    override func tearDown() { bag.removeAll() }

    // MARK: Helpers

    private func makeVM(local: String, match: FakeGKMatch = FakeGKMatch(),
                        preferred: String = "science", chose: Bool = false)
    -> (vm: RealtimeGameViewModel, match: FakeGKMatch) {
        let vm = RealtimeGameViewModel(match: match, bank: Fixtures.bank(["science", "history"]),
                                       localPlayerId: local, preferredCategory: preferred, chose: chose)
        return (vm, match)
    }

    /// Deliver a message the way GameKit does (nonisolated delegate hop), then
    /// let the resulting main-actor task run.
    private func deliver(_ message: RealtimeMessage, to vm: RealtimeGameViewModel, from match: FakeGKMatch) async {
        vm.match(match, didReceive: message.encoded(), fromRemotePlayer: match.fakePlayers[0])
        await drain()
    }

    private func drain() async { for _ in 0..<12 { await Task.yield() } }

    /// Wait (no sleeping) for a time-driven phase change such as the reveal hold.
    private func wait(for vm: RealtimeGameViewModel, until predicate: @escaping (RealtimeGameViewModel.Phase) -> Bool,
                      timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) async {
        if predicate(vm.phase) { return }
        let exp = expectation(description: "phase")
        exp.assertForOverFulfill = false
        vm.$phase.dropFirst().sink { if predicate($0) { exp.fulfill() } }.store(in: &bag)
        await fulfillment(of: [exp], timeout: timeout)
        XCTAssertTrue(predicate(vm.phase), file: file, line: line)
    }

    /// A started host (local id sorts first) on category `science`.
    private func startedHost() async -> (vm: RealtimeGameViewModel, match: FakeGKMatch) {
        let (vm, match) = makeVM(local: "a-me", chose: true)
        await deliver(.hello(name: "Bea", category: "history", chose: false), to: vm, from: match)
        return (vm, match)
    }

    /// A started guest (local id sorts last) playing `rounds` rounds.
    private func startedGuest(rounds: Int = 3) async -> (vm: RealtimeGameViewModel, match: FakeGKMatch) {
        let (vm, match) = makeVM(local: "z-me")
        await deliver(.config(categoryID: "science", seed: 42, totalRounds: rounds), to: vm, from: match)
        return (vm, match)
    }

    private func wrongIndex(_ vm: RealtimeGameViewModel) -> Int {
        ((vm.currentQuestion?.correctIndex ?? 0) + 1) % 4
    }

    // MARK: Handshake

    func testHostSendsHelloThenConfigOnceOpponentHelloArrives() async {
        let (vm, match) = makeVM(local: "a-me", preferred: "science", chose: true)
        XCTAssertTrue(vm.isHost)
        XCTAssertEqual(vm.phase, .connecting)
        XCTAssertEqual(match.sentMessages { if case .hello(_, let c, let ch) = $0 { return [c, "\(ch)"] } else { return nil } },
                       [["science", "true"]])
        XCTAssertTrue(match.sentMessages { if case .config = $0 { return true } else { return nil } }.isEmpty,
                      "No config before the opponent's preference is known")

        await deliver(.hello(name: "Bea", category: "history", chose: false), to: vm, from: match)

        let configs = match.sentMessages { m -> String? in
            if case .config(let c, _, let r) = m { return "\(c)/\(r)" } else { return nil } }
        XCTAssertEqual(configs, ["science/7"], "Chooser's category wins")
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertNotNil(vm.currentQuestion)
        XCTAssertEqual(vm.opponentDisplayName, "Bea")
        XCTAssertEqual(vm.localSlot, .one)
        XCTAssertEqual(vm.roundLabel, "1 / 7")
    }

    func testHostAdoptsOpponentCategoryWhenOnlyTheyChose() async {
        let (vm, match) = makeVM(local: "a-me", preferred: "science", chose: false)
        await deliver(.hello(name: "Bea", category: "history", chose: true), to: vm, from: match)
        let cats = match.sentMessages { m -> String? in if case .config(let c, _, _) = m { return c } else { return nil } }
        XCTAssertEqual(cats, ["history"])
    }

    func testGuestWaitsForConfigAndIgnoresDuplicates() async {
        let (vm, match) = makeVM(local: "z-me")
        XCTAssertFalse(vm.isHost)
        XCTAssertEqual(vm.localSlot, .two)
        XCTAssertEqual(vm.phase, .connecting)
        await deliver(.hello(name: "Bea", category: "science", chose: true), to: vm, from: match)
        XCTAssertEqual(vm.phase, .connecting, "A guest never starts on hello alone")

        await deliver(.config(categoryID: "history", seed: 5, totalRounds: 4), to: vm, from: match)
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.roundLabel, "1 / 4")
        let first = vm.currentQuestion?.id

        await deliver(.config(categoryID: "science", seed: 99, totalRounds: 2), to: vm, from: match)
        XCTAssertEqual(vm.currentQuestion?.id, first, "A repeated config must not restart the game")
        XCTAssertEqual(vm.roundLabel, "1 / 4")
    }

    func testHostIgnoresConfigFromOpponent() async {
        let (vm, match) = await startedHost()
        let q = vm.currentQuestion?.id
        await deliver(.config(categoryID: "history", seed: 1, totalRounds: 1), to: vm, from: match)
        XCTAssertEqual(vm.currentQuestion?.id, q)
        XCTAssertEqual(vm.roundLabel, "1 / 7")
    }

    func testHostResendsConfigWhenHelloArrivesAfterStart() async {
        let (vm, match) = await startedHost()
        let before = match.sent.count
        await deliver(.hello(name: "Bea", category: "history", chose: false), to: vm, from: match)
        let resent = match.sent.dropFirst(before).compactMap { m -> String? in
            if case .config(let c, _, _) = m { return c } else { return nil } }
        XCTAssertEqual(resent, ["science"])
        XCTAssertEqual(vm.phase, .answering)
    }

    func testHandshakeDefersUntilEveryoneIsConnected() async {
        let match = FakeGKMatch(opponents: [], expected: 1)
        let (vm, _) = makeVM(local: "a-me", match: match)
        XCTAssertTrue(match.sent.isEmpty, "Nothing is sent while a player is still expected")
        XCTAssertEqual(vm.phase, .connecting)

        match.fakeExpected = 0
        match.fakePlayers = [FakeGKPlayer(id: "b-opp", name: "")]
        vm.match(match, player: match.fakePlayers[0], didChange: .connected)
        await drain()
        XCTAssertEqual(match.sent.count, 1)
        XCTAssertEqual(vm.opponentDisplayName, Player.shownName(""), "An unnamed opponent falls back to the placeholder")
        XCTAssertTrue(vm.isHost)
    }

    func testUnknownPlayerStateDoesNothing() async {
        let (vm, match) = makeVM(local: "a-me")
        vm.match(match, player: match.fakePlayers[0], didChange: .unknown)
        await drain()
        XCTAssertEqual(vm.phase, .connecting)
        XCTAssertFalse(vm.opponentDidLeave)
    }

    func testGarbageDataIsIgnored() async {
        let (vm, match) = await startedHost()
        vm.match(match, didReceive: Data("not json".utf8), fromRemotePlayer: match.fakePlayers[0])
        await drain()
        XCTAssertEqual(vm.phase, .answering)
    }

    // MARK: Answer race

    func testLocalCorrectThenOpponentWrongWinsTheDraw() async {
        let (vm, match) = await startedHost()
        let q = vm.currentQuestion!
        vm.answer(index: q.correctIndex)
        XCTAssertEqual(vm.phase, .waitingOpponent)
        XCTAssertTrue(vm.localAnsweredCorrectly)
        XCTAssertEqual(vm.selectedIndex, q.correctIndex)
        let sentAnswers = match.sentMessages { m -> Bool? in if case .answer(0, let c, _, _) = m { return c } else { return nil } }
        XCTAssertEqual(sentAnswers, [true])

        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 2), to: vm, from: match)
        guard case .drawing(let grid) = vm.phase else { return XCTFail("expected drawing, got \(vm.phase)") }
        XCTAssertEqual(grid.seed, vm.watchGrid.seed)
        XCTAssertTrue(vm.opponentAnsweredThisRound)

        vm.broadcastFlip(3)
        vm.completeDraw(slots: [3, 1], busted: false, pot: 7)
        XCTAssertEqual(vm.localScore, 7)
        XCTAssertEqual(vm.phase, .revealing)
        XCTAssertTrue(vm.isRevealing)
        XCTAssertTrue(match.sent.contains(.flip(round: 0, slot: 3)))
        XCTAssertTrue(match.sent.contains(.draw(round: 0, slots: [3, 1], busted: false, pot: 7)))

        // Completing again outside a drawing phase is a no-op.
        vm.completeDraw(slots: [0], busted: true, pot: 99)
        XCTAssertEqual(vm.localScore, 7)
    }

    func testOpponentAnswersFirstAndWrongLocalLosesTheRace() async {
        let (vm, match) = await startedHost()
        let q = vm.currentQuestion!
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 1), to: vm, from: match)
        XCTAssertTrue(vm.opponentAnsweredThisRound)
        XCTAssertEqual(vm.phase, .answering, "A wrong opponent answer doesn't end my turn")
        vm.answer(index: q.correctIndex)
        guard case .drawing = vm.phase else { return XCTFail("expected drawing, got \(vm.phase)") }
    }

    func testOpponentFasterCorrectAnswerEndsLocalTurnImmediately() async {
        let (vm, match) = await startedHost()
        // Their reaction time of 0s can never be beaten: my clock is already past it.
        await deliver(.answer(round: 0, correct: true, points: 0, seconds: 0), to: vm, from: match)
        XCTAssertEqual(vm.phase, .watchingDraw)
        let mine = match.sentMessages { m -> Bool? in if case .answer(0, let c, _, _) = m { return c } else { return nil } }
        XCTAssertEqual(mine, [false], "Losing the race reports a non-winning answer")

        // The opponent's live draw.
        await deliver(.flip(round: 0, slot: 4), to: vm, from: match)
        await deliver(.flip(round: 0, slot: 4), to: vm, from: match)
        await deliver(.flip(round: 5, slot: 2), to: vm, from: match)
        XCTAssertEqual(vm.liveOpponentDraw, [4], "Duplicate and other-round flips are ignored")
        await deliver(.draw(round: 0, slots: [4, 6], busted: true, pot: 0), to: vm, from: match)
        XCTAssertEqual(vm.liveOpponentDraw, [4, 6], "Authoritative list replaces the live one")
        XCTAssertTrue(vm.opponentBusted)
        XCTAssertEqual(vm.opponentScore, 0)
        XCTAssertNotNil(vm.opponentDrawSummary)
    }

    func testOpponentCorrectButSlowerSetsRaceDeadlineAndLocalCanStillWin() async {
        let (vm, match) = await startedHost()
        let q = vm.currentQuestion!
        await deliver(.answer(round: 0, correct: true, points: 0, seconds: 600), to: vm, from: match)
        XCTAssertEqual(vm.phase, .answering, "Still within their reaction time")
        vm.answer(index: q.correctIndex)
        guard case .drawing = vm.phase else { return XCTFail("faster local correct answer must win, got \(vm.phase)") }
    }

    func testBothWrongSkipsTheDrawAndReveals() async {
        let (vm, match) = await startedHost()
        vm.answer(index: wrongIndex(vm))
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 3), to: vm, from: match)
        XCTAssertEqual(vm.phase, .revealing)
        XCTAssertEqual(vm.localScore, 0)
    }

    func testTimeoutAnswerHasNoSelection() async {
        let (vm, _) = await startedHost()
        vm.answer(index: -1)
        XCTAssertNil(vm.selectedIndex)
        XCTAssertFalse(vm.localAnsweredCorrectly)
        XCTAssertEqual(vm.phase, .waitingOpponent)
        // A second answer in the same round is ignored.
        vm.answer(index: 0)
        XCTAssertNil(vm.selectedIndex)
    }

    func testAnswerBeforeStartIsIgnored() async {
        let (vm, match) = makeVM(local: "z-me")
        vm.answer(index: 0)
        XCTAssertEqual(vm.phase, .connecting)
        XCTAssertTrue(match.sentMessages { m -> Bool? in if case .answer = m { return true } else { return nil } }.isEmpty)
    }

    func testTickerCountsDownWhileAnswering() async {
        let (vm, _) = await startedHost()
        let start = vm.timeRemaining
        let exp = expectation(description: "tick")
        vm.$timeRemaining.dropFirst().sink { if $0 < start { exp.fulfill() } }.store(in: &bag)
        await fulfillment(of: [exp], timeout: 5)
        XCTAssertLessThan(vm.timeRemaining, start)
    }

    // MARK: Disconnects

    func testOpponentDisconnectMidGame() async {
        let (vm, match) = await startedHost()
        vm.match(match, player: match.fakePlayers[0], didChange: .disconnected)
        await drain()
        XCTAssertEqual(vm.phase, .opponentLeft)
        XCTAssertTrue(vm.opponentDidLeave)
    }

    func testMatchFailureEndsTheGame() async {
        let (vm, match) = await startedHost()
        vm.match(match, didFailWithError: NSError(domain: "t", code: 1))
        await drain()
        XCTAssertEqual(vm.phase, .opponentLeft)
    }

    func testLeaveDisconnectsTheMatch() async {
        let (vm, match) = makeVM(local: "a-me")
        vm.leave()
        vm.leaveAfterMatch()
        XCTAssertEqual(match.disconnectCount, 2)
    }

    func testRematchBeforeFinishIsIgnored() async {
        let (vm, match) = await startedHost()
        vm.requestRematch()
        XCTAssertFalse(vm.localWantsRematch)
        await deliver(.rematch, to: vm, from: match)
        XCTAssertFalse(vm.opponentWantsRematch)
    }

    // MARK: Whole matches (use the real reveal hold, ~2 s each)

    func testGuestWinsOneRoundMatchThenRematches() async {
        let (g, gm) = await startedGuest(rounds: 1)
        XCTAssertFalse(g.isHost)
        g.answer(index: g.currentQuestion!.correctIndex)
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 9), to: g, from: gm)
        guard case .drawing = g.phase else { return XCTFail("\(g.phase)") }
        g.completeDraw(slots: [0], busted: false, pot: 4)
        await wait(for: g, until: { $0 == .finished })

        let result = g.resultMatch
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.outcome, .player2Won, "Guest is player two and scored 4 to 0")
        XCTAssertEqual(result?.player2.id, "z-me")
        XCTAssertEqual(result?.player1.id, "b-opp")

        // Rematch: they ask first, then we accept.
        await deliver(.rematch, to: g, from: gm)
        XCTAssertTrue(g.opponentWantsRematch)
        g.requestRematch()
        XCTAssertTrue(gm.sent.contains(.rematch))
        XCTAssertEqual(g.phase, .connecting, "Guest waits for the host's fresh config")
        XCTAssertEqual(g.localScore, 0)
        XCTAssertNil(g.resultMatch)
        XCTAssertFalse(g.localWantsRematch)

        await deliver(.config(categoryID: "science", seed: 77, totalRounds: 1), to: g, from: gm)
        XCTAssertEqual(g.phase, .answering)
    }

    func testResultsStayUpAfterLateDisconnect() async {
        let (g, gm) = await startedGuest(rounds: 1)
        g.answer(index: wrongIndex(g))
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 1), to: g, from: gm)
        await wait(for: g, until: { $0 == .finished })
        XCTAssertEqual(g.resultMatch?.outcome, .tied)
        g.match(gm, player: gm.fakePlayers[0], didChange: .disconnected)
        await drain()
        XCTAssertEqual(g.phase, .finished, "Results stay up after a late disconnect")
        XCTAssertTrue(g.opponentDidLeave)
        g.match(gm, didFailWithError: nil)
        await drain()
        XCTAssertEqual(g.phase, .finished)
    }

    func testTiedMatchHostRematch() async {
        // Host plays a full 7-round match by timing everyone out.
        let (vm, match) = await startedHost()
        for r in 0..<7 {
            XCTAssertEqual(vm.currentRoundForTest, r)
            vm.answer(index: vm.wrongIndexForTest)
            await deliver(.answer(round: r, correct: false, points: 0, seconds: 1), to: vm, from: match)
            XCTAssertEqual(vm.phase, .revealing)
            await wait(for: vm, until: { $0 == .answering || $0 == .finished })
        }
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertEqual(vm.resultMatch?.outcome, .tied)

        // We ask first; the host restarts the moment they agree.
        vm.requestRematch()
        vm.requestRematch()   // second tap is ignored
        XCTAssertEqual(match.sent.filter { $0 == .rematch }.count, 1)
        XCTAssertTrue(vm.localWantsRematch)
        await deliver(.rematch, to: vm, from: match)
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.roundLabel, "1 / 7")
        XCTAssertNil(vm.resultMatch)

    }
}

private extension RealtimeGameViewModel {
    var currentRoundForTest: Int { currentRound }
    var wrongIndexForTest: Int { ((currentQuestion?.correctIndex ?? 0) + 1) % 4 }
}
