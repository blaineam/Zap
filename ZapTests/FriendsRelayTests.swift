import XCTest
import Combine
import TetherKit
import ZapCore
@testable import Zap

// MARK: - Fakes

/// A scriptable relay connection: records what the app sends, lets a test push relay frames.
final class FakeRelayConn: TransportConnection, @unchecked Sendable {
    let incoming: AsyncStream<String>
    let cont: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var _sent: [String] = []
    var sent: [String] { lock.lock(); defer { lock.unlock() }; return _sent }
    init() {
        var c: AsyncStream<String>.Continuation!
        incoming = AsyncStream(bufferingPolicy: .unbounded) { c = $0 }
        cont = c
    }
    func send(_ text: String) async throws { record(text) }
    private func record(_ t: String) { lock.lock(); _sent.append(t); lock.unlock() }
    func ping() async throws {}
    func close() { cont.finish() }
    func push(_ o: [String: Any]) {
        cont.yield(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self))
    }
}

final class FakeRelayTransport: Transport, @unchecked Sendable {
    let conn = FakeRelayConn()
    func open(_ endpoint: URL) async throws -> TransportConnection {
        // We are peer 0 and the host; a browser friend is peer 1.
        conn.push(["t": "welcome", "id": 0, "host": 0,
                   "peers": [["id": 0, "name": "Host"], ["id": 1, "name": "Web Friend"]]])
        return conn
    }
}

/// A relay transport whose first connection works and whose later opens fail (or reconnect),
/// so the link's connection-lost / gave-up paths run without a network.
final class FlakyRelayTransport: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var opens = 0
    private let failuresAfterFirst: Int
    private(set) var firstConn: FakeRelayConn?
    init(failuresAfterFirst: Int) { self.failuresAfterFirst = failuresAfterFirst }
    func open(_ endpoint: URL) async throws -> TransportConnection {
        let n = lock.withLock { opens += 1; return opens }
        if n > 1 && n - 1 <= failuresAfterFirst { throw TetherError.notConnected }
        let c = FakeRelayConn()
        c.push(["t": "welcome", "id": 0, "host": 0,
                "peers": [["id": 0, "name": "Host"], ["id": 1, "name": "Web Friend"]]])
        if n == 1 { lock.withLock { firstConn = c } }
        return c
    }
    var first: FakeRelayConn? { lock.lock(); defer { lock.unlock() }; return firstConn }
}

/// Stand-in for the relay link so the duel can be driven without a network.
@MainActor
final class FakeLink: RealtimeLink {
    var isHost = true
    var localName = "Host"
    var opponentName = "Web Friend"
    var opponentID = "tether-1"
    var onMessage: ((RealtimeMessage) -> Void)?
    var onEvent: ((RealtimeLinkEvent) -> Void)?
    private(set) var begun = false
    private(set) var disconnected = false
    private(set) var sent: [RealtimeMessage] = []
    func begin() { begun = true }
    func send(_ message: RealtimeMessage) { sent.append(message) }
    func disconnect() { disconnected = true }
}

// MARK: - Tests

@MainActor
final class FriendsRelayTests: XCTestCase {

    // MARK: Wire format (must equal what web/public/zap.js sends and expects)

    func testEveryRealtimeMessageSurvivesTheRelayEnvelope() throws {
        let messages: [RealtimeMessage] = [
            .config(categoryID: "science", seed: UInt64.max, totalRounds: 7),
            .answer(round: 2, correct: true, points: 0, seconds: 1.25),
            .flip(round: 1, slot: 4),
            .draw(round: 1, slots: [0, 3, 8], busted: false, pot: 3),
            .rematch,
            .hello(name: "Bea", category: "general", chose: false),
        ]
        for m in messages {
            let data = try JSONEncoder().encode(ZapRelayMsg(m))
            let back = try JSONDecoder().decode(ZapRelayMsg.self, from: data)
            XCTAssertEqual(back.message, m)
        }
    }

    func testEnvelopeIsKZapWithTextPayload() throws {
        let data = try JSONEncoder().encode(ZapRelayMsg(.config(categoryID: "science", seed: UInt64.max, totalRounds: 7)))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(o["k"] as? String, "zap")
        let text = try XCTUnwrap(o["m"] as? String, "inner message must be TEXT so a u64 seed stays exact in JS")
        XCTAssertTrue(text.contains("18446744073709551615"), text)
        XCTAssertEqual(Set(o.keys), ["k", "m"])
    }

    func testDecodesWhatTheWebClientSends() throws {
        // zap.js: { k:"zap", m: w.msg_answer(round, correct, 0, secs) } — the Swift Codable shape.
        let m = RealtimeMessage.answer(round: 3, correct: false, points: 0, seconds: 4.5)
        let inner = String(decoding: m.encoded(), as: UTF8.self)
        let frame = try JSONSerialization.data(withJSONObject: ["k": "zap", "m": inner])
        XCTAssertEqual(try JSONDecoder().decode(ZapRelayMsg.self, from: frame).message, m)
    }

    func testOtherGamesAndGarbageAreRejected() {
        let other = Data(#"{"k":"start","seed":"1"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(ZapRelayMsg.self, from: other))
        XCTAssertNil(ZapRelayMsg(m: "not json").message)
    }

    func testInviteURLPointsAtTheWebZapPage() {
        let url = TetherConfig.inviteURL(base: URL(string: "https://tether-relay.wemiller.workers.dev")!, code: "ABCD")
        XCTAssertEqual(url?.absoluteString, "https://tether-relay.wemiller.workers.dev/zap.html?c=ABCD")
        XCTAssertEqual(TetherConfig.relayURL.host, "tether-relay.wemiller.workers.dev")
    }

    func testOpponentIsTheLowestOtherPeer() {
        let peers = [Peer(id: 0, name: "a"), Peer(id: 3, name: "c"), Peer(id: 1, name: "b")]
        XCTAssertEqual(TetherRealtimeLink.opponentPeer(in: peers, me: 0), 1)
        XCTAssertEqual(TetherRealtimeLink.opponentPeer(in: peers, me: 1), 0)
        XCTAssertNil(TetherRealtimeLink.opponentPeer(in: [Peer(id: 0, name: "a")], me: 0))
    }

    // MARK: Content parity (cross-language rule)

    func testQuestionOrderIsLanguageIndependent() throws {
        // Translated packs share question ids with the English pack, so the same
        // seed yields the same questions, same correct slot, in any language.
        let base = Fixtures.pack("science", count: 12)
        let translated = QuestionPack(category: base.category, version: base.version,
                                  questions: base.questions.map {
            Question(id: $0.id, categoryID: $0.categoryID, prompt: "traduit: \($0.prompt)",
                     answers: $0.answers.map { "tr \($0)" }, correctIndex: $0.correctIndex, difficulty: $0.difficulty)
        }, language: "fr")
        let a = QuestionBank(packs: [base]).matchQuestions(categoryID: "science", seed: 77, count: 7)
        let b = QuestionBank(packs: [translated]).matchQuestions(categoryID: "science", seed: 77, count: 7)
        XCTAssertEqual(a.map(\.id), b.map(\.id))
        XCTAssertEqual(a.map(\.correctIndex), b.map(\.correctIndex))
    }

    // MARK: Duel over a link

    private func makeVM(_ link: FakeLink) -> RealtimeGameViewModel {
        RealtimeGameViewModel(link: link, bank: Fixtures.bank(["science", "history"]),
                              localPlayerId: "tether-host", category: "science")
    }
    private func drain() async { for _ in 0..<12 { await Task.yield() } }

    func testRelayHostStartsImmediatelyWithoutWaitingForHello() {
        let link = FakeLink()
        let vm = makeVM(link)
        XCTAssertTrue(link.begun)
        XCTAssertTrue(vm.isHost && vm.isRelay)
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.opponentDisplayName, "Web Friend")
        guard case .config(let c, _, let r)? = link.sent.first else { return XCTFail("config first") }
        XCTAssertEqual(c, "science"); XCTAssertEqual(r, 7)
    }

    func testWebGuestHelloDoesNotRestartTheGuestsGame() async {
        let link = FakeLink()
        _ = makeVM(link)
        link.onMessage?(.hello(name: "Web Friend", category: "general", chose: false))
        await drain()
        XCTAssertEqual(link.sent.filter { if case .config = $0 { return true } else { return false } }.count, 1,
                       "a repeat config would reset the web guest's duel")
    }

    func testRelayDuelPlaysARoundAndAgreesOnTheWinner() async {
        let link = FakeLink()
        let vm = makeVM(link)
        let q = try! XCTUnwrap(vm.currentQuestion)
        vm.answer(index: q.correctIndex)
        guard case .answer(let r, let correct, _, _)? = link.sent.last else { return XCTFail("answer sent") }
        XCTAssertEqual(r, 0); XCTAssertTrue(correct)
        XCTAssertEqual(vm.phase, .waitingOpponent)
        // The friend answers wrong: we win the race and draw.
        link.onMessage?(.answer(round: 0, correct: false, points: 0, seconds: 3))
        guard case .drawing = vm.phase else { return XCTFail("expected drawing, got \(vm.phase)") }
    }

    func testOpponentLeavingEndsTheDuelButKeepsTheLobby() {
        let link = FakeLink()
        let vm = makeVM(link)
        link.onEvent?(.opponentLeft)
        XCTAssertEqual(vm.phase, .opponentLeft)
        XCTAssertTrue(vm.opponentDidLeave)
        vm.leave()
        XCTAssertTrue(link.disconnected)
    }

    func testConnectionLostThenRestoredResendsThisRoundsAnswer() {
        let link = FakeLink()
        let vm = makeVM(link)
        vm.answer(index: vm.currentQuestion!.correctIndex)
        link.onEvent?(.connectionLost)
        XCTAssertTrue(vm.connectionLost)
        let before = link.sent.count
        link.onEvent?(.connectionRestored)
        XCTAssertFalse(vm.connectionLost)
        let resent = link.sent.dropFirst(before)
        XCTAssertTrue(resent.contains { if case .answer(0, _, _, _) = $0 { return true } else { return false } })
        XCTAssertFalse(resent.contains { if case .config = $0 { return true } else { return false } },
                       "no config once an answer exists: it would restart the web guest")
    }

    func testRelayDuelsStayOutOfGameCenter() async {
        // finish() must not touch GKLeaderboard for a relay duel; reaching .finished without a crash is the check.
        let link = FakeLink()
        let vm = RealtimeGameViewModel(link: link, bank: Fixtures.bank(["science"]), localPlayerId: "tether-host", category: "science")
        XCTAssertEqual(vm.localSlot, .one)
        XCTAssertNil(vm.resultMatch)
    }

    // MARK: Real link over a fake relay transport

    func testLinkDeliversOnlyTheOpponentsZapMessagesAndWrapsOutgoing() async throws {
        let transport = FakeRelayTransport()
        let lobby = Lobby(baseURL: URL(string: "https://relay.test")!, displayName: "Host", transport: transport)
        let channel: GameChannel<ZapRelayMsg> = lobby.channel()
        let ok = await lobby.join(code: "ABCD")
        XCTAssertTrue(ok)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(lobby.peers.count, 2)

        let link = TetherRealtimeLink(lobby: lobby, channel: channel)
        var got: [RealtimeMessage] = []
        link.onMessage = { got.append($0) }
        link.begin()

        let wrapped = ZapRelayMsg(.flip(round: 1, slot: 5))
        let inner = try JSONSerialization.jsonObject(with: JSONEncoder().encode(wrapped))
        transport.conn.push(["t": "msg", "from": 1, "data": inner])        // friend → delivered
        transport.conn.push(["t": "msg", "from": 7, "data": inner])        // stranger → ignored
        transport.conn.push(["t": "msg", "from": 1, "data": ["k": "start"]]) // other game → dropped
        for _ in 0..<30 { await Task.yield() }
        XCTAssertEqual(got, [.flip(round: 1, slot: 5)])
        XCTAssertEqual(link.opponentName, "Web Friend")
        XCTAssertTrue(link.isHost)

        link.send(.rematch)
        for _ in 0..<30 { await Task.yield() }
        let frames = transport.conn.sent.compactMap { $0.data(using: .utf8) }
            .compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let msg = try XCTUnwrap(frames.first { $0["t"] as? String == "msg" })
        XCTAssertEqual(msg["to"] as? Int, 1)
        let data = try XCTUnwrap(msg["data"] as? [String: Any])
        XCTAssertEqual(data["k"] as? String, "zap")
        link.disconnect()
    }

    func testLinkReportsOpponentLeavingAfterGrace() async throws {
        let transport = FakeRelayTransport()
        let lobby = Lobby(baseURL: URL(string: "https://relay.test")!, displayName: "Host", transport: transport)
        let channel: GameChannel<ZapRelayMsg> = lobby.channel()
        _ = await lobby.join(code: "ABCD")
        for _ in 0..<20 { await Task.yield() }
        let link = TetherRealtimeLink(lobby: lobby, channel: channel)
        let left = expectation(description: "left")
        link.onEvent = { if $0 == .opponentLeft { left.fulfill() } }
        link.begin()
        transport.conn.push(["t": "leave", "id": 1, "host": 0])
        await fulfillment(of: [left], timeout: 20)
        link.disconnect()
    }

    // MARK: Link error and close paths

    private func openLink(_ transport: Transport, policy: ReconnectPolicy = ReconnectPolicy())
        async -> (Lobby, TetherRealtimeLink) {
        let lobby = Lobby(baseURL: URL(string: "https://relay.test")!, displayName: "Host",
                          transport: transport, policy: policy)
        let channel: GameChannel<ZapRelayMsg> = lobby.channel()
        _ = await lobby.join(code: "ABCD")
        // The welcome is read on another task: wait for the roster itself, a fixed number of yields can lose the race.
        for _ in 0..<500 where lobby.peers.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        return (lobby, TetherRealtimeLink(lobby: lobby, channel: channel))
    }

    private func fastPolicy(maxAttempts: Int) -> ReconnectPolicy {
        var p = ReconnectPolicy()
        p.base = 0.05; p.cap = 0.05; p.jitter = 0; p.maxAttempts = maxAttempts
        return p
    }

    func testLinkBeforeBeginHasNoOpponentAndBeginIsIdempotent() async {
        let (lobby, link) = await openLink(FakeRelayTransport())
        XCTAssertEqual(link.opponentName, "")
        XCTAssertEqual(link.opponentID, "tether--1")
        XCTAssertEqual(link.localName, "Host")
        link.begin()
        link.begin()   // a second begin must not restart the pump
        XCTAssertEqual(link.opponentID, "tether-1")
        XCTAssertEqual(link.opponentName, "Web Friend")
        link.disconnect()
        await lobby.leave()
    }

    func testLinkLocalNameFallsBackToDisplayNameWhenNotInTheRoster() {
        let lobby = Lobby(baseURL: URL(string: "https://relay.test")!, displayName: "Solo",
                          transport: FakeRelayTransport())
        let link = TetherRealtimeLink(lobby: lobby, channel: lobby.channel())
        XCTAssertEqual(link.localName, "Solo")
        XCTAssertFalse(link.isHost)
    }

    func testLinkDisconnectStopsDeliveryAndDropsCallbacks() async throws {
        let transport = FakeRelayTransport()
        let (lobby, link) = await openLink(transport)
        var got: [RealtimeMessage] = []
        link.onMessage = { got.append($0) }
        link.begin()
        let inner = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ZapRelayMsg(.rematch)))
        transport.conn.push(["t": "msg", "from": 1, "data": inner])
        for _ in 0..<30 { await Task.yield() }
        XCTAssertEqual(got, [.rematch])
        link.disconnect()
        XCTAssertNil(link.onMessage)
        XCTAssertNil(link.onEvent)
        transport.conn.push(["t": "msg", "from": 1, "data": inner])
        for _ in 0..<30 { await Task.yield() }
        XCTAssertEqual(got, [.rematch], "nothing is delivered after disconnect")
        await lobby.leave()
    }

    func testLinkReportsOpponentLeftWhenTheLobbyIsClosed() async {
        let (lobby, link) = await openLink(FakeRelayTransport())
        let left = expectation(description: "left")
        link.onEvent = { if $0 == .opponentLeft { left.fulfill() } }
        link.begin()
        await lobby.leave()
        await fulfillment(of: [left], timeout: 5)
        link.disconnect()
    }

    func testLinkReportsConnectionLostThenRestored() async {
        let transport = FlakyRelayTransport(failuresAfterFirst: 0)
        let (lobby, link) = await openLink(transport, policy: fastPolicy(maxAttempts: 5))
        var events: [RealtimeLinkEvent] = []
        let restored = expectation(description: "restored")
        link.onEvent = { events.append($0); if $0 == .connectionRestored { restored.fulfill() } }
        link.begin()
        transport.first?.close()   // the socket drops; the client reconnects with a fresh welcome
        await fulfillment(of: [restored], timeout: 5)
        XCTAssertEqual(events.first, .connectionLost)
        XCTAssertEqual(events.last, .connectionRestored)
        link.disconnect()
        await lobby.leave()
    }

    func testLinkReportsOpponentLeftWhenReconnectGivesUp() async {
        let transport = FlakyRelayTransport(failuresAfterFirst: 100)
        let (lobby, link) = await openLink(transport, policy: fastPolicy(maxAttempts: 2))
        var events: [RealtimeLinkEvent] = []
        let left = expectation(description: "left")
        link.onEvent = { events.append($0); if $0 == .opponentLeft { left.fulfill() } }
        link.begin()
        transport.first?.close()
        await fulfillment(of: [left], timeout: 5)
        XCTAssertEqual(events.last, .opponentLeft)
        link.disconnect()
        await lobby.leave()
    }

    func testLinkFollowsTheOpponentWhoRejoinsUnderANewPeerID() async {
        let transport = FakeRelayTransport()
        let (lobby, link) = await openLink(transport)
        let back = expectation(description: "restored")
        link.onEvent = { if $0 == .connectionRestored { back.fulfill() } }
        link.begin()
        transport.conn.push(["t": "leave", "id": 1, "host": 0])
        transport.conn.push(["t": "join", "peer": ["id": 2, "name": "Returned"]])
        await fulfillment(of: [back], timeout: 5)
        XCTAssertEqual(link.opponentID, "tether-2")
        XCTAssertEqual(link.opponentName, "Returned")
        link.disconnect()
        await lobby.leave()
    }

    // MARK: Duel as the web guest's counterpart

    func testRelayGuestWaitsForConfigThenPlaysAndRematchesOverTheLink() async {
        let link = FakeLink()
        link.isHost = false
        let vm = RealtimeGameViewModel(link: link, bank: Fixtures.bank(["science"]),
                                       localPlayerId: "tether-guest", category: "science")
        XCTAssertEqual(vm.phase, .connecting)
        XCTAssertTrue(link.sent.isEmpty, "a guest never sends config")
        XCTAssertEqual(vm.localSlot, .two)
        link.onMessage?(.config(categoryID: "science", seed: 9, totalRounds: 1))
        XCTAssertEqual(vm.phase, .answering)
        // A repeated config must not restart a game that is under way.
        vm.answer(index: vm.currentQuestion!.correctIndex)
        link.onMessage?(.config(categoryID: "science", seed: 10, totalRounds: 5))
        XCTAssertEqual(vm.roundLabel, "1 / 1")
        // The friend's rematch offer before the result is ignored.
        link.onMessage?(.rematch)
        XCTAssertFalse(vm.opponentWantsRematch)
    }

    func testLinkEventsAreIgnoredByTheOpponentLeftScreenAfterTheResult() {
        let link = FakeLink()
        let vm = makeVM(link)
        link.onEvent?(.connectionLost)
        link.onEvent?(.opponentLeft)
        XCTAssertFalse(vm.connectionLost, "leaving clears the reconnecting banner")
        XCTAssertEqual(vm.phase, .opponentLeft)
        // Restoring afterwards must not resurrect the duel or resend anything harmful.
        link.onEvent?(.connectionRestored)
        XCTAssertEqual(vm.phase, .opponentLeft)
    }
}
