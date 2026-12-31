import XCTest
import Combine
import SwiftUI
import SpriteKit
import GameKit
import ZapCore
@testable import Zap

/// Renders the online screens (and the wide layouts the iPhone-portrait UI
/// tests never reach) inside a real window, one phase at a time, driven by
/// view models over fake matches. These assert the screens build and lay out
/// for every phase and that the lobby routes Game Center events to the right
/// game screen; they don't tap (the logic behind each tap is unit-tested on
/// the view models).
@MainActor
final class ScreenRenderTests: XCTestCase {

    private var windows: [UIWindow] = []
    private var td: TestDefaults!
    override func setUp() async throws { td = TestDefaults() }
    override func tearDown() async throws {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        td.tearDown()
    }

    nonisolated private static let phone = CGSize(width: 393, height: 852)
    nonisolated private static let wide = CGSize(width: 1100, height: 700)

    @discardableResult
    private func host<V: View>(_ view: V, size: CGSize = ScreenRenderTests.phone) -> UIWindow {
        let w = UIWindow(frame: CGRect(origin: .zero, size: size))
        // Attach to the host app's scene so SwiftUI's lifecycle (onReceive, onAppear) is live.
        w.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let hc = UIHostingController(rootView: view)
        w.rootViewController = hc
        w.makeKeyAndVisible()
        hc.view.layoutIfNeeded()
        windows.append(w)
        return w
    }

    /// The hosted content actually laid out to something with a size.
    private func assertRendered(_ w: UIWindow, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        w.rootViewController?.view.layoutIfNeeded()
        let fitted = w.rootViewController?.view.sizeThatFits(w.bounds.size) ?? .zero
        XCTAssertGreaterThan(fitted.width, 0, message, file: file, line: line)
        XCTAssertGreaterThan(fitted.height, 0, message, file: file, line: line)
    }

    private func spin() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        // Nudge SwiftUI's update cycle on the offscreen hosts.
        for w in windows { w.rootViewController?.view.setNeedsLayout(); w.rootViewController?.view.layoutIfNeeded() }
        CATransaction.flush()
    }

    /// Bounded run-loop pump until `condition` holds (no fixed sleeps).
    private func pump(until condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() {
            spin()
            await Task.yield()
        }
        XCTAssertTrue(condition(), "condition not reached", file: file, line: line)
    }

    private func deliver(_ message: RealtimeMessage, to vm: RealtimeGameViewModel, from match: FakeGKMatch) async {
        vm.match(match, didReceive: message.encoded(), fromRemotePlayer: match.fakePlayers[0])
        for _ in 0..<12 { await Task.yield() }
    }

    private func guest(rounds: Int = 3) async -> (RealtimeGameViewModel, FakeGKMatch) {
        let match = FakeGKMatch()
        let vm = RealtimeGameViewModel(match: match, bank: Fixtures.bank(["science"]), localPlayerId: "z-me",
                                       preferredCategory: "science", chose: false)
        await deliver(.config(categoryID: "science", seed: 42, totalRounds: rounds), to: vm, from: match)
        return (vm, match)
    }

    private func science() -> TriviaCategory? { Fixtures.bank(["science"]).category("science") }

    // MARK: Realtime screen

    func testRealtimeScreenRendersEveryInPlayPhase() async {
        let (vm, match) = await guest()
        let view = RealtimeGameView(vm: vm, category: science(), onExit: {})
        // answering, stacked and wide
        assertRendered(host(view), "answering/stacked")
        assertRendered(host(view, size: Self.wide), "answering/wide")

        // opponent answered first (indicator) then I answer correctly and wait
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 1), to: vm, from: match)
        vm.answer(index: vm.currentQuestion!.correctIndex)
        guard case .drawing = vm.phase else { return XCTFail("expected drawing, got \(vm.phase)") }
        assertRendered(host(view), "drawing")
        assertRendered(host(view, size: Self.wide), "drawing/wide")
    }

    func testRealtimeScreenWaitingConnectingAndWatching() async {
        // connecting
        let match = FakeGKMatch(opponents: [], expected: 1)
        let connecting = RealtimeGameViewModel(match: match, bank: Fixtures.bank(["science"]), localPlayerId: "a",
                                               preferredCategory: "science", chose: true)
        XCTAssertEqual(connecting.phase, .connecting)
        assertRendered(host(RealtimeGameView(vm: connecting, category: nil, onExit: {})), "connecting")

        // waiting, got it right
        let (vm, gm) = await guest()
        let view = RealtimeGameView(vm: vm, category: science(), onExit: {})
        vm.answer(index: vm.currentQuestion!.correctIndex)
        XCTAssertEqual(vm.phase, .waitingOpponent)
        assertRendered(host(view), "waiting/correct")
        assertRendered(host(view, size: Self.wide), "waiting/correct/wide")

        // waiting, got it wrong
        let (vm2, _) = await guest()
        vm2.answer(index: -1)
        assertRendered(host(RealtimeGameView(vm: vm2, category: nil, onExit: {})), "waiting/wrong")

        // opponent won the race: watching, live flips and a bust
        let (vm3, gm3) = await guest()
        await deliver(.answer(round: 0, correct: true, points: 0, seconds: 0), to: vm3, from: gm3)
        XCTAssertEqual(vm3.phase, .watchingDraw)
        let watching = RealtimeGameView(vm: vm3, category: nil, onExit: {})
        assertRendered(host(watching), "watching")
        await deliver(.flip(round: 0, slot: 2), to: vm3, from: gm3)
        await deliver(.draw(round: 0, slots: [2, 3], busted: true, pot: 0), to: vm3, from: gm3)
        assertRendered(host(watching), "watching/bust")
        _ = gm
    }

    func testRealtimeScreenOpponentLeftAndResultsStates() async {
        let (vm, gm) = await guest(rounds: 1)
        let view = RealtimeGameView(vm: vm, category: science(), onExit: {})
        vm.answer(index: -1)
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 1), to: vm, from: gm)
        assertRendered(host(view), "revealing")

        let exp = expectation(description: "finished")
        let sub = vm.$phase.sink { if $0 == .finished { exp.fulfill() } }
        await fulfillment(of: [exp], timeout: 8)
        sub.cancel()
        assertRendered(host(view), "results/default rematch controls")
        assertRendered(host(view, size: Self.wide), "results/wide")

        await deliver(.rematch, to: vm, from: gm)
        assertRendered(host(view), "results/opponent wants rematch")
        vm.match(gm, player: gm.fakePlayers[0], didChange: .disconnected)
        for _ in 0..<12 { await Task.yield() }
        assertRendered(host(view), "results/opponent left")

        // Mid-game disconnect screen.
        let (vm2, gm2) = await guest()
        vm2.match(gm2, player: gm2.fakePlayers[0], didChange: .disconnected)
        for _ in 0..<12 { await Task.yield() }
        XCTAssertEqual(vm2.phase, .opponentLeft)
        assertRendered(host(RealtimeGameView(vm: vm2, category: nil, onExit: {})), "opponent left")
    }

    func testRealtimeScreenWaitingOnMyRematchRequest() async {
        let (vm, gm) = await guest(rounds: 1)
        vm.answer(index: -1)
        await deliver(.answer(round: 0, correct: false, points: 0, seconds: 1), to: vm, from: gm)
        let exp = expectation(description: "finished")
        let sub = vm.$phase.sink { if $0 == .finished { exp.fulfill() } }
        await fulfillment(of: [exp], timeout: 8)
        sub.cancel()
        vm.requestRematch()
        XCTAssertTrue(vm.localWantsRematch)
        assertRendered(host(RealtimeGameView(vm: vm, category: nil, onExit: {})), "waiting for accept")
    }

    // MARK: Friends (relay) screens

    private func friends(_ model: AppModel) -> some View {
        FriendsLobbyView().environmentObject(model).environmentObject(SoundManager.shared)
    }

    /// The lobby's relay state is private to the view, and an invite needs the real network,
    /// so this covers the offline-first screen (explainer, create-invite panel, category grid)
    /// signed in and out; the invite/joined/ready panels are covered by the duel screens below
    /// and the relay link tests.
    func testFriendsLobbyRendersEveryPhase() {
        assertRendered(host(friends(lobbyModel(signedIn: true))), "idle/signed in")
        assertRendered(host(friends(lobbyModel(signedIn: false))), "idle/signed out")
    }

    func testFriendsLobbyWideLayout() {
        assertRendered(host(friends(lobbyModel(signedIn: true)), size: Self.wide), "idle/wide")
    }

    func testRelayDuelScreenRendersGuestHostAndLeaveStates() async {
        // Guest: connecting until the host's config arrives.
        let link = FakeLink()
        link.isHost = false
        let vm = RealtimeGameViewModel(link: link, bank: Fixtures.bank(["science"]),
                                       localPlayerId: "tether-guest", category: "science")
        XCTAssertEqual(vm.phase, .connecting)
        XCTAssertTrue(vm.isRelay)
        let view = RealtimeGameView(vm: vm, category: science(), onExit: {})
        assertRendered(host(view), "relay/connecting")

        link.onMessage?(.config(categoryID: "science", seed: 42, totalRounds: 1))
        XCTAssertEqual(vm.phase, .answering)
        assertRendered(host(view), "relay/answering")
        assertRendered(host(view, size: Self.wide), "relay/answering/wide")

        // Our connection drops and returns.
        link.onEvent?(.connectionLost)
        XCTAssertTrue(vm.connectionLost)
        assertRendered(host(view), "relay/reconnecting")
        link.onEvent?(.connectionRestored)
        XCTAssertFalse(vm.connectionLost)

        // Play the single round out to the results screen.
        vm.answer(index: -1)
        link.onMessage?(.answer(round: 0, correct: false, points: 0, seconds: 1))
        let exp = expectation(description: "finished")
        let sub = vm.$phase.sink { if $0 == .finished { exp.fulfill() } }
        await fulfillment(of: [exp], timeout: 8)
        sub.cancel()
        assertRendered(host(view), "relay/results")
        assertRendered(host(view, size: Self.wide), "relay/results/wide")

        vm.requestRematch()
        XCTAssertTrue(link.sent.contains(.rematch))
        assertRendered(host(view), "relay/waiting on rematch")

        // The friend leaves after the result: the screen stays on the result with a way back.
        link.onEvent?(.opponentLeft)
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertTrue(vm.opponentDidLeave)
        assertRendered(host(view), "relay/results/opponent left")

        // Mid-duel departure as the host.
        let hostLink = FakeLink()
        let hostVM = RealtimeGameViewModel(link: hostLink, bank: Fixtures.bank(["science"]),
                                           localPlayerId: "tether-host", category: "science")
        let hostView = RealtimeGameView(vm: hostVM, category: science(), onExit: {})
        assertRendered(host(hostView), "relay/host answering")
        hostLink.onEvent?(.opponentLeft)
        XCTAssertEqual(hostVM.phase, .opponentLeft)
        assertRendered(host(hostView), "relay/opponent left")
    }

    // MARK: Turn-based screen

    func testOnlineScreenRendersItsPhases() async {
        let gk = FakeGKTurnMatch(participants: [FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You")),
                                                FakeGKParticipant(player: FakeGKPlayer(id: "p2", name: "Challenger"))])
        let handler = TurnEventHandler(ledger: ProcessedMatchLedger(defaults: td.defaults), localPlayerID: { "p1" }, recordResult: { _, _ in })
        let vm = OnlineGameViewModel(match: Fixtures.match(rounds: 2), gkMatch: gk, bank: Fixtures.bank(["science"]),
                                     gameCenter: GameCenterManager(platform: FakeGCPlatform()), turnEvents: handler, localPlayerId: "p1")
        let view = OnlineGameView(vm: vm, category: science(), onExit: {})
        assertRendered(host(view), "answering")
        vm.answer(index: vm.currentQuestion!.correctIndex)
        assertRendered(host(view), "revealing")
        var drawing = false
        let sub = vm.$phase.sink { if case .drawing = $0 { drawing = true } }
        await pump(until: { drawing })
        sub.cancel()
        assertRendered(host(view), "drawing")

        // A one-round match answered in full shows the hand-off screen.
        var done = Fixtures.match(rounds: 1)
        done.recordAnswer(Fixtures.answer(true, pts: 3), by: .one)
        let waiting = OnlineGameViewModel(match: done, gkMatch: gk, bank: Fixtures.bank(["science"]),
                                          gameCenter: GameCenterManager(platform: FakeGCPlatform()), turnEvents: handler, localPlayerId: "p1")
        assertRendered(host(OnlineGameView(vm: waiting, category: nil, onExit: {})), "waiting for opponent")
    }

    // MARK: Lobby routing

    private func lobbyModel(signedIn: Bool) -> AppModel {
        let platform = FakeGCPlatform()
        platform.isAuthenticated = signedIn
        let model = AppModel(store: ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: nil)),
                             gameCenterPlatform: platform, achievements: AchievementsManager(defaults: td.defaults),
                             defaults: td.defaults)
        model.bank = Fixtures.bank(["science", "history"])
        if signedIn { model.gameCenter.didAuthenticate() }
        return model
    }

    private func lobby(_ model: AppModel) -> some View {
        GameCenterLobbyView().environmentObject(model).environmentObject(SoundManager.shared)
    }

    func testLobbyRendersSignedInAndSignedOut() {
        assertRendered(host(lobby(lobbyModel(signedIn: true))), "signed in")
        assertRendered(host(lobby(lobbyModel(signedIn: false))), "signed out")
    }

    func testLobbyStartsARealtimeGameFromAnAcceptedInvite() async {
        let model = lobbyModel(signedIn: true)
        let match = FakeGKMatch(expected: 1)   // still connecting
        model.gameCenter.pendingRealtimeMatch = match
        host(lobby(model))   // the lobby sees the waiting invite as soon as it appears
        await pump(until: { model.gameCenter.pendingRealtimeMatch == nil })
        XCTAssertNotNil(match.delegate, "A realtime view model took over the match")
    }

    func testLobbyOpensATurnBasedMatchFromANotification() async {
        let model = lobbyModel(signedIn: true)
        let gk = FakeGKTurnMatch(id: "turn-7", participants: [
            FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You")),
            FakeGKParticipant(player: FakeGKPlayer(id: "p2", name: "Challenger")),
        ])
        await model.turnEvents.handle(.turnReceived(gk, didBecomeActive: true))
        XCTAssertNotNil(model.turnEvents.openMatchRequest)
        host(lobby(model))
        await pump(until: { !gk.savedTurns.isEmpty })
        XCTAssertEqual(gk.savedTurns.count, 1, "A fresh match is seeded and saved")
        XCTAssertNil(model.turnEvents.openMatchRequest)

        // The match was removed from Game Center: the handler quits it and the lobby closes it.
        await model.turnEvents.handle(.matchRemoved(gk))
        XCTAssertEqual(model.turnEvents.removedMatchID, "turn-7")
        XCTAssertEqual(gk.quitOutOfTurn, 1)
        assertRendered(windows.last!)
    }

    func testLobbyIgnoresAMatchWithNoOpponent() async {
        let model = lobbyModel(signedIn: true)
        let gk = FakeGKTurnMatch(participants: [FakeGKParticipant(player: FakeGKPlayer(id: "p1", name: "You"))])
        await model.turnEvents.handle(.turnReceived(gk, didBecomeActive: true))
        host(lobby(model))
        await pump(until: { model.turnEvents.openMatchRequest == nil })
        for _ in 0..<20 { spin() }
        XCTAssertTrue(gk.savedTurns.isEmpty, "Nothing is saved for a match with nobody to play")
    }

    // MARK: Wide layouts of the local screens

    func testGameViewWideAndStackedLayouts() {
        let model = lobbyModel(signedIn: false)
        let config = GameConfig(categoryID: "science", mode: .solo, totalRounds: 3, seed: 5)
        let view = GameView(config: config, bank: model.bank)
            .environmentObject(model).environmentObject(SoundManager.shared)
        assertRendered(host(view), "stacked")
        assertRendered(host(view, size: Self.wide), "wide")
    }

    func testMainMenuWideAndSignedInLayouts() {
        let signedIn = lobbyModel(signedIn: true)
        let menu = MainMenuView().environmentObject(signedIn).environmentObject(SoundManager.shared)
        assertRendered(host(menu), "stacked")
        assertRendered(host(menu, size: Self.wide), "wide")
        let loading = lobbyModel(signedIn: false)
        loading.contentReady = false
        let m2 = MainMenuView().environmentObject(loading).environmentObject(SoundManager.shared)
        assertRendered(host(m2, size: Self.wide), "wide/loading")
        assertRendered(host(m2), "stacked/loading")
    }

    // MARK: Menu ambiance

    func testAmbianceSceneBuildsSparksAndBolts() {
        let scene = MenuAmbianceScene(size: CGSize(width: 400, height: 860))
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 400, height: 860))
        view.presentScene(scene)
        XCTAssertEqual(scene.children.compactMap { $0 as? SKEmitterNode }.count, 2)
        XCTAssertTrue(scene.hasActions(), "Bolts are scheduled")

        // Resizing re-spans the emitters.
        scene.size = CGSize(width: 1000, height: 700)
        for e in scene.children.compactMap({ $0 as? SKEmitterNode }) {
            XCTAssertEqual(e.position.x, 500, accuracy: 0.01)
            XCTAssertEqual(e.particlePositionRange.dx, 1100, accuracy: 0.01)
        }

        let before = scene.children.count
        scene.distantBolt()
        XCTAssertEqual(scene.children.count, before + 1)
        XCTAssertEqual(scene.children.last?.alpha, 0)
    }
}
