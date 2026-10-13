import XCTest
import GameKit
import ZapCore
@testable import Zap

/// `GameCenterManager` against a fake platform and fake matches. The real
/// GameKit calls (matchmaking, leaderboard submission, the auth handler and the
/// system sheets) are deliberately not exercised.
@MainActor
final class GameCenterManagerTests: XCTestCase {

    private func participants(_ ids: [String]) -> [GKTurnBasedParticipant] {
        ids.map { FakeGKParticipant(player: FakeGKPlayer(id: $0, name: "Name \($0)")) }
    }

    // MARK: Resolving a match

    func testResolveMatchDecodesExistingState() async throws {
        let existing = Fixtures.match(rounds: 4)
        let gk = FakeGKTurnMatch(data: try JSONEncoder().encode(existing), participants: participants(["p1", "p2"]))
        let gc = GameCenterManager(platform: FakeGCPlatform())
        let resolved = try await gc.resolveMatch(gk, categoryID: "x", totalRounds: 9, localPlayer: Player(id: "p1", displayName: "You"))
        XCTAssertEqual(resolved, existing)
        XCTAssertTrue(gk.savedTurns.isEmpty, "Existing state is not re-saved")
    }

    func testResolveMatchSeedsAndSavesAFreshMatch() async throws {
        let gk = FakeGKTurnMatch(participants: participants(["p9", "a1"]))
        let gc = GameCenterManager(platform: FakeGCPlatform())
        let me = Player(id: "p9", displayName: "Me")
        let resolved = try await gc.resolveMatch(gk, categoryID: "science", totalRounds: 5, localPlayer: me)
        XCTAssertEqual(resolved.categoryID, "science")
        XCTAssertEqual(resolved.totalRounds, 5)
        XCTAssertEqual(resolved.player1.id, "a1", "Lexically smaller id is player one")
        XCTAssertEqual(resolved.player2.id, "p9")
        XCTAssertEqual(gk.savedTurns.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(Match.self, from: gk.savedTurns[0]), resolved)
    }

    func testResolveMatchEmptyDataTreatedAsFresh() async throws {
        let gk = FakeGKTurnMatch(data: Data(), participants: [
            FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You")),
            FakeGKParticipant(player: FakeGKPlayer(id: "p2", name: "")),
        ])
        let gc = GameCenterManager(platform: FakeGCPlatform())
        let resolved = try await gc.resolveMatch(gk, categoryID: "science", totalRounds: 3, localPlayer: Player(id: "p1", displayName: "You"))
        XCTAssertEqual(resolved.player2.displayName, "Opponent", "Unnamed opponent gets the placeholder")
    }

    func testResolveMatchWithoutOpponentThrowsNotAuthenticated() async {
        let gc = GameCenterManager(platform: FakeGCPlatform())
        let alone = FakeGKTurnMatch(participants: participants(["p1"]))
        let blank = FakeGKTurnMatch(participants: [FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You")),
                                                   FakeGKParticipant(player: nil)])
        let emptyID = FakeGKTurnMatch(participants: participants(["p1", ""]))
        for gk in [alone, blank, emptyID] {
            do {
                _ = try await gc.resolveMatch(gk, categoryID: "science", totalRounds: 3, localPlayer: Player(id: "p1", displayName: "You"))
                XCTFail("should throw")
            } catch {
                XCTAssertEqual(error as? GameCenterManager.GameCenterError, .notAuthenticated)
                XCTAssertEqual(error.localizedDescription, GameCenterManager.GameCenterError.notAuthenticated.errorDescription)
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
    }

    // MARK: Ending a turn

    func testEndTurnPassesTheTurnToTheOtherParticipants() async throws {
        let gk = FakeGKTurnMatch(participants: participants(["p1", "p2"]))
        let gc = GameCenterManager(platform: FakeGCPlatform())
        var m = Fixtures.match(rounds: 2)
        m.recordAnswer(Fixtures.answer(true), by: .one)
        try await gc.endTurn(gk, match: m)
        XCTAssertEqual(gk.endedTurns.count, 1)
        XCTAssertTrue(gk.endedMatches.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(Match.self, from: gk.endedTurns[0].data), m)
    }

    func testEndTurnOnACompleteMatchEndsItWithOutcomes() async throws {
        let gk = FakeGKTurnMatch(participants: participants(["p1", "p2"]) + [FakeGKParticipant(player: nil)])
        let gc = GameCenterManager(platform: FakeGCPlatform())
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(true, pts: 5), by: .one)
        m.recordAnswer(Fixtures.answer(false), by: .two)
        try await gc.endTurn(gk, match: m)
        XCTAssertEqual(gk.endedMatches.count, 1)
        XCTAssertTrue(gk.endedTurns.isEmpty)
        // Each real participant got an outcome (the nil-player one is skipped).
        let outcomes = gk.participants.compactMap { $0.player == nil ? nil : $0.matchOutcome }
        XCTAssertEqual(outcomes.count, 2)
        XCTAssertFalse(outcomes.contains(.none))
    }

    // MARK: Auth state and guards

    func testDidAuthenticatePublishesThePlatformPlayer() {
        let platform = FakeGCPlatform()
        platform.playerID = "G:42"; platform.displayName = "Zed"
        platform.isAuthenticated = true
        let gc = GameCenterManager(platform: platform)
        XCTAssertFalse(gc.isAuthenticated)
        gc.didAuthenticate()
        XCTAssertTrue(gc.isAuthenticated)
        XCTAssertEqual(gc.localPlayer?.id, "G:42")
        XCTAssertEqual(gc.localPlayer?.displayName, "Zed")
        XCTAssertTrue(gc.isListenerRegistered)
    }

    func testSignedOutSubmissionsAreNoOps() async {
        let gc = GameCenterManager(platform: FakeGCPlatform())
        await gc.submitWin()
        await gc.submitSoloHigh(100)
        await gc.submitBigRound(10)
        await gc.submitLuckyStreak(4)
        XCTAssertNil(gc.lastError)
    }

    func testNonPositiveCardScoresAreNotSubmittedEvenWhenSignedIn() async {
        let platform = FakeGCPlatform(); platform.isAuthenticated = true
        let gc = GameCenterManager(platform: platform)
        gc.didAuthenticate()
        await gc.submitBigRound(0)
        await gc.submitLuckyStreak(-1)
        XCTAssertNil(gc.lastError)
    }

    func testLeaderboardIDsComeFromTheCoreCatalogue() {
        XCTAssertEqual(GameCenterManager.winsLeaderboardID, AchievementEngine.Leaderboard.wins)
        XCTAssertEqual(GameCenterManager.soloHighLeaderboardID, AchievementEngine.Leaderboard.soloHigh)
        XCTAssertEqual(GameCenterManager.bigRoundLeaderboardID, AchievementEngine.Leaderboard.bigRound)
        XCTAssertEqual(GameCenterManager.luckyStreakLeaderboardID, AchievementEngine.Leaderboard.luckyStreak)
    }

    // MARK: The registered listener routes turn events

    private func registeredListener(_ platform: FakeGCPlatform) -> GKTurnBasedEventListener {
        platform.registered[0] as GKTurnBasedEventListener
    }

    func testListenerRoutesTurnEventsToTheHandler() async {
        let platform = FakeGCPlatform(); platform.isAuthenticated = true
        let gc = GameCenterManager(platform: platform)
        var events: [String] = []
        gc.registerTurnListener { event in
            switch event {
            case .turnReceived(let h, let active): events.append("turn:\(h.turnMatchID):\(active)")
            case .matchEnded(let h): events.append("ended:\(h.turnMatchID)")
            case .matchRemoved(let h): events.append("removed:\(h.turnMatchID)")
            }
        }
        XCTAssertTrue(gc.isListenerRegistered)
        let listener = registeredListener(platform)
        let player = FakeGKPlayer(id: "p1", name: "You")
        let gk = FakeGKTurnMatch(id: "m7", participants: participants(["p1", "p2"]))
        listener.player?(player, receivedTurnEventFor: gk, didBecomeActive: true)
        listener.player?(player, matchEnded: gk)
        listener.player?(player, wantsToQuitMatch: gk)
        for _ in 0..<200 where events.count < 3 { await Task.yield() }
        XCTAssertEqual(events, ["turn:m7:true", "ended:m7", "removed:m7"])
    }

    func testDispatchWithoutHandlerIsHarmless() async {
        let gc = GameCenterManager(platform: FakeGCPlatform())
        await gc.dispatch(.matchEnded(FakeGKTurnMatch(participants: [])))
    }

    func testAssignSlotsGivesDistinctColours() {
        let (p1, p2) = GameCenterManager.assignSlots(local: Player(id: "b", displayName: "B"), opponent: Player(id: "a", displayName: "A"))
        XCTAssertEqual(p1.id, "a")
        XCTAssertNotEqual(p1.colorHex, p2.colorHex)
    }

    func testShowDashboardWhileSignedOutDoesNothing() {
        AchievementsManager(defaults: UserDefaults(suiteName: "ZapTests.dash.\(UUID().uuidString)")!).showDashboard()
    }
}
