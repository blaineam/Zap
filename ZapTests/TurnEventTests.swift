import XCTest
import GameKit
import ZapCore
@testable import Zap

// MARK: - Fakes

@MainActor
private final class FakePlatform: GameCenterPlatform {
    var isAuthenticated = false
    var playerID = "p1"
    var displayName = "You"
    private(set) var registered: [GKLocalPlayerListener] = []
    func register(_ listener: GKLocalPlayerListener) { registered.append(listener) }
}

@MainActor
private final class FakeMatch: TurnBasedMatchHandle {
    let turnMatchID: String
    var turnMatchData: Data?
    var lastActivityDate: Date?
    private(set) var quitBy: [String] = []
    init(id: String = "gk-match-1", match: Match?, lastActivity: Date? = Date()) {
        turnMatchID = id
        turnMatchData = match.flatMap { try? JSONEncoder().encode($0) }
        lastActivityDate = lastActivity
    }
    func quitMatch(localPlayerID: String) async throws { quitBy.append(localPlayerID) }
}

/// A 1-round match between p1 (slot one) and p2 (slot two); p1 wins when complete.
private func duel(complete: Bool) -> Match {
    var m = Fixtures.match(rounds: 1)
    m.recordAnswer(Fixtures.answer(true, pts: 5), by: .one)
    if complete { m.recordAnswer(Fixtures.answer(false), by: .two) }
    return m
}

// MARK: - Listener registration

@MainActor
final class TurnListenerRegistrationTests: XCTestCase {

    func testListenerRegistersOnceAfterAuthenticationEvenOnReAuth() {
        let platform = FakePlatform()
        let gc = GameCenterManager(platform: platform)
        gc.registerTurnListener { _ in }
        XCTAssertEqual(platform.registered.count, 0, "Never registered before sign-in")
        XCTAssertFalse(gc.isListenerRegistered)

        platform.isAuthenticated = true
        gc.didAuthenticate()
        XCTAssertEqual(platform.registered.count, 1)
        XCTAssertTrue(gc.isAuthenticated)
        XCTAssertEqual(gc.localPlayer?.id, "p1")

        // Game Center re-calls the auth handler (foreground, re-auth).
        gc.didAuthenticate()
        gc.didAuthenticate()
        gc.registerListenerIfNeeded()
        XCTAssertEqual(platform.registered.count, 1, "Re-auth must not register a second listener")
    }

    func testAuthenticateWhenAlreadySignedInRegisters() async {
        let platform = FakePlatform()
        platform.isAuthenticated = true
        let gc = GameCenterManager(platform: platform)
        await gc.authenticate()
        await gc.authenticate()
        XCTAssertEqual(platform.registered.count, 1)
    }

    func testAppModelRoutesTurnEventsToItsHandler() async {
        let td = TestDefaults(); defer { td.tearDown() }
        let platform = FakePlatform()
        platform.isAuthenticated = true
        let achievements = AchievementsManager(defaults: td.defaults)
        let model = AppModel(store: ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: nil)),
                             gameCenterPlatform: platform, achievements: achievements, defaults: td.defaults)
        model.gameCenter.didAuthenticate()
        XCTAssertEqual(platform.registered.count, 1)

        await model.gameCenter.dispatch(.matchEnded(FakeMatch(match: duel(complete: true))))
        XCTAssertEqual(achievements.stats.matchesPlayed, 1, "Listener event reached the stats")
        XCTAssertEqual(achievements.stats.wins, 1)

        // Tapping a turn notification sends the player to the online screen.
        await model.gameCenter.dispatch(.turnReceived(FakeMatch(id: "other", match: duel(complete: false)),
                                                      didBecomeActive: true))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(model.route, .online)
    }
}

// MARK: - Event handling + exactly-once recording

@MainActor
final class TurnEventHandlerTests: XCTestCase {
    private var td: TestDefaults!
    override func setUp() async throws { td = TestDefaults() }
    override func tearDown() async throws { td.tearDown() }

    private var recorded: [(PlayerSlot, Match)] = []
    private func makeHandler(player: String = "p1", defaults: UserDefaults? = nil,
                             now: Date = Date().addingTimeInterval(-60)) -> TurnEventHandler {
        TurnEventHandler(ledger: ProcessedMatchLedger(defaults: defaults ?? td.defaults, now: now),
                         localPlayerID: { player },
                         recordResult: { [unowned self] slot, match in self.recorded.append((slot, match)) })
    }

    func testMatchEndedRecordsOnceIncludingReplayedDuplicate() async {
        let h = makeHandler()
        let gk = FakeMatch(match: duel(complete: true))
        await h.handle(.matchEnded(gk))
        await h.handle(.matchEnded(gk))   // replayed duplicate
        await h.handle(.turnReceived(gk, didBecomeActive: false)) // same final state via a turn event
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded.first?.0, .one)
    }

    func testReplayAfterRelaunchDoesNotDoubleCount() async {
        let gk = FakeMatch(match: duel(complete: true))
        await makeHandler().handle(.matchEnded(gk))
        // "Relaunch": a fresh handler + ledger over the same persisted defaults.
        await makeHandler().handle(.matchEnded(gk))
        XCTAssertEqual(recorded.count, 1)
    }

    func testIncompleteMatchIsNotRecordedButUpdatesState() async {
        let h = makeHandler()
        let gk = FakeMatch(match: duel(complete: false))
        await h.handle(.turnReceived(gk, didBecomeActive: false))
        XCTAssertTrue(recorded.isEmpty)
        XCTAssertEqual(h.latestUpdate?.handle.turnMatchID, gk.turnMatchID)
        XCTAssertEqual(h.latestUpdate?.match.answersGiven(by: .one), 1)
        XCTAssertNil(h.openMatchRequest, "Background turn events don't open the match")

        await h.handle(.turnReceived(gk, didBecomeActive: true))
        XCTAssertEqual(h.openMatchRequest?.turnMatchID, gk.turnMatchID)
    }

    func testFinishingDeviceAndOtherDeviceBothEndUpWithCorrectStats() async {
        let finishedMatch = duel(complete: true)
        // Two devices, separate storage, sharing one Game Center match.
        let tdA = TestDefaults(), tdB = TestDefaults()
        defer { tdA.tearDown(); tdB.tearDown() }
        let statsA = AchievementsManager(defaults: tdA.defaults)
        let statsB = AchievementsManager(defaults: tdB.defaults)
        func handler(_ player: String, _ d: UserDefaults, _ s: AchievementsManager) -> TurnEventHandler {
            TurnEventHandler(ledger: ProcessedMatchLedger(defaults: d, now: Date().addingTimeInterval(-60)),
                             localPlayerID: { player },
                             recordResult: { slot, m in s.recordCompletedMatch(localSlot: slot, match: m, isVersus: true) })
        }
        let deviceA = handler("p1", tdA.defaults, statsA)  // finishes the match
        let deviceB = handler("p2", tdB.defaults, statsB)  // gets the listener event
        let gkOnA = FakeMatch(match: finishedMatch), gkOnB = FakeMatch(match: finishedMatch)

        // A: OnlineGameViewModel's end-of-turn path, then a matchEnded echo.
        XCTAssertTrue(deviceA.recordCompletionIfNeeded(handle: gkOnA, match: finishedMatch))
        await deviceA.handle(.matchEnded(gkOnA))
        // B: the listener's matchEnded, replayed, then B opens the finished match.
        await deviceB.handle(.matchEnded(gkOnB))
        await deviceB.handle(.matchEnded(gkOnB))
        XCTAssertFalse(deviceB.recordCompletionIfNeeded(handle: gkOnB, match: finishedMatch))

        XCTAssertEqual(statsA.stats.matchesPlayed, 1); XCTAssertEqual(statsA.stats.wins, 1)
        XCTAssertEqual(statsB.stats.matchesPlayed, 1); XCTAssertEqual(statsB.stats.wins, 0)
    }

    func testMatchFinishedBeforeLedgerExistedIsNotCountedAgain() async {
        // The ledger was created now; the match last moved a day ago — under
        // the old code the finishing device already counted it.
        let h = makeHandler(now: Date())
        let gk = FakeMatch(match: duel(complete: true), lastActivity: Date().addingTimeInterval(-86_400))
        await h.handle(.matchEnded(gk))
        XCTAssertTrue(recorded.isEmpty)
    }

    func testMatchRemovedQuitsAndCleansUp() async {
        let h = makeHandler()
        let gk = FakeMatch(match: duel(complete: false))
        await h.handle(.turnReceived(gk, didBecomeActive: true))
        XCTAssertNotNil(h.openMatchRequest)
        XCTAssertNotNil(h.latestUpdate)

        await h.handle(.matchRemoved(gk))
        XCTAssertEqual(gk.quitBy, ["p1"], "Resigns the local player in Game Center")
        XCTAssertNil(h.openMatchRequest)
        XCTAssertNil(h.latestUpdate)
        XCTAssertEqual(h.removedMatchID, gk.turnMatchID)
        XCTAssertTrue(recorded.isEmpty)
    }

    func testSignedOutOrNonParticipantRecordsNothing() async {
        let gk = FakeMatch(match: duel(complete: true))
        await TurnEventHandler(ledger: ProcessedMatchLedger(defaults: td.defaults, now: Date().addingTimeInterval(-60)),
                               localPlayerID: { nil },
                               recordResult: { [unowned self] s, m in self.recorded.append((s, m)) })
            .handle(.matchEnded(gk))
        await makeHandler(player: "stranger").handle(.matchEnded(gk))
        XCTAssertTrue(recorded.isEmpty)
        // …and a later, legitimate participant still gets it.
        await makeHandler(player: "p2").handle(.matchEnded(gk))
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded.first?.0, .two)
    }

    func testLedgerIsPerPlayerAndBounded() {
        let ledger = ProcessedMatchLedger(defaults: td.defaults)
        XCTAssertTrue(ledger.insert(player: "p1", match: "m"))
        XCTAssertFalse(ledger.insert(player: "p1", match: "m"))
        XCTAssertTrue(ledger.insert(player: "p2", match: "m"), "Another signed-in player is separate")
        for i in 0..<(ProcessedMatchLedger.capacity + 10) { ledger.insert(player: "p1", match: "x\(i)") }
        let reopened = ProcessedMatchLedger(defaults: td.defaults)
        XCTAssertTrue(reopened.contains(player: "p1", match: "x\(ProcessedMatchLedger.capacity + 9)"))
        XCTAssertFalse(reopened.contains(player: "p1", match: "m"), "Oldest entries fall off")
        XCTAssertEqual(reopened.createdAt, ledger.createdAt, "Creation date persists")
    }
}
