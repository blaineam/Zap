import XCTest
import ZapCore
@testable import Zap

// MARK: - Payload codec

final class MatchPayloadCodecTests: XCTestCase {

    private func playedMatch() -> Match {
        var m = Fixtures.match(rounds: 7, originator: "orig-uuid")
        for r in 0..<7 {
            m.recordAnswer(Fixtures.answer(true, pts: 3, secs: 1.5, round: r, draw: (m.gridSeed(round: r), [0, 1])), by: .one)
            m.recordAnswer(Fixtures.answer(r % 2 == 0, pts: r % 2 == 0 ? 2 : 0, secs: 4, round: r), by: .two)
        }
        return m
    }

    func testFullMatchRoundTripsThroughCompressedPath() throws {
        let m = playedMatch()
        XCTAssertTrue(m.isComplete)
        let encoded = MatchPayloadCodec.encode(m)
        XCTAssertTrue(encoded.hasPrefix("z."), "A 14-answer match compresses well — must use the LZFSE path")
        let rawJSONBase64 = try JSONEncoder().encode(m).base64EncodedString()
        XCTAssertLessThan(encoded.count, rawJSONBase64.count)
        let decoded = try XCTUnwrap(MatchPayloadCodec.decode(encoded))
        XCTAssertEqual(decoded, m)
        XCTAssertEqual(decoded.answersByPlayer[.one]?.first?.drawnSlots, [0, 1])
        XCTAssertEqual(decoded.iMessageOriginatorId, "orig-uuid")
    }

    func testEncodedPayloadIsURLQuerySafe() throws {
        let m = playedMatch()
        let encoded = MatchPayloadCodec.encode(m)
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "zap_match", value: encoded)]
        let url = try XCTUnwrap(comps.url)
        let back = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        XCTAssertEqual(back, encoded, "The payload must survive the MSMessage URL round trip")
        XCTAssertEqual(MatchPayloadCodec.decode(try XCTUnwrap(back)), m)
    }

    func testLegacyRawBase64PayloadDecodes() throws {
        let m = Fixtures.match()
        let legacy = try JSONEncoder().encode(m).base64EncodedString()
        XCTAssertFalse(legacy.hasPrefix("z."))
        XCTAssertEqual(MatchPayloadCodec.decode(legacy), m)
    }

    func testGarbageIsRejected() throws {
        let good = MatchPayloadCodec.encode(playedMatch())
        XCTAssertNil(MatchPayloadCodec.decode(""))
        XCTAssertNil(MatchPayloadCodec.decode("z."))
        XCTAssertNil(MatchPayloadCodec.decode("not base64 at all!"))
        XCTAssertNil(MatchPayloadCodec.decode("z.!!!!"))
        XCTAssertNil(MatchPayloadCodec.decode("z." + Data((0..<64).map { UInt8($0) }).base64EncodedString()))
        XCTAssertNil(MatchPayloadCodec.decode(Data(#"{"id":"x"}"#.utf8).base64EncodedString()))
        XCTAssertNil(MatchPayloadCodec.decode(String(good.prefix(good.count / 2))), "A truncated bubble must not decode")
    }

    func testOversizedPayloadIsRefusedBeforeDecoding() {
        let huge = String(repeating: "A", count: MatchPayloadCodec.maxEncodedBytes + 1)
        XCTAssertNil(MatchPayloadCodec.decode(huge))
        XCTAssertNil(MatchPayloadCodec.decode("z." + huge))
    }
}

// MARK: - Anti-tamper bridge

final class IMessageMatchBridgeTests: XCTestCase {
    private var td: TestDefaults!

    override func setUp() {
        td = TestDefaults()
        IMessageMatchBridge.defaultsOverride = td.defaults
    }
    override func tearDown() {
        IMessageMatchBridge.defaultsOverride = nil
        td.tearDown()
    }

    private func advanced(_ m: Match, answers: Int) -> Match {
        var m = m
        for i in 0..<answers { m.recordAnswer(Fixtures.answer(true, pts: 1, round: i / 2), by: m.currentResponder) }
        return m
    }

    func testReplayedOlderBubbleResolvesToStoredSnapshot() {
        let base = Fixtures.match()
        let after1 = advanced(base, answers: 1)
        let after3 = advanced(base, answers: 3)
        IMessageMatchBridge.recordMatchProgress(after3)

        // Re-opening an older bubble (only 1 answer) must not rewind the match.
        let resolved = IMessageMatchBridge.resolveIncomingMatch(after1)
        XCTAssertEqual(resolved, after3)
        XCTAssertEqual(resolved.totalAnswers, 3)
    }

    func testEqualOrNewerIncomingWins() {
        let base = Fixtures.match()
        let after2 = advanced(base, answers: 2)
        let after4 = advanced(base, answers: 4)
        IMessageMatchBridge.recordMatchProgress(after2)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(after2), after2)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(after4), after4)
    }

    func testProgressIsMonotonicAndNeverRegresses() {
        let base = Fixtures.match()
        let after4 = advanced(base, answers: 4)
        IMessageMatchBridge.recordMatchProgress(after4)
        IMessageMatchBridge.recordMatchProgress(advanced(base, answers: 1)) // must be ignored
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(base), after4)
    }

    func testProgressIsTrackedPerMatch() {
        let a = advanced(Fixtures.match(), answers: 3)
        let b = Fixtures.match()
        IMessageMatchBridge.recordMatchProgress(a)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(b), b, "Another match's progress must not leak")
    }

    func testUnknownMatchPassesThrough() {
        let m = advanced(Fixtures.match(), answers: 2)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(m), m)
        XCTAssertEqual(IMessageMatchBridge.progress(in: m), 2)
    }

    func testPendingTurnSaveLoadClear() {
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        let m = advanced(Fixtures.match(), answers: 1)
        IMessageMatchBridge.savePendingTurn(m)
        XCTAssertEqual(IMessageMatchBridge.loadPendingTurn(), m)
        let newer = advanced(Fixtures.match(), answers: 2)
        IMessageMatchBridge.savePendingTurn(newer)
        XCTAssertEqual(IMessageMatchBridge.loadPendingTurn(), newer, "Only one pending turn is kept")
        IMessageMatchBridge.clearPendingTurn()
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
    }

    func testCorruptPendingTurnLoadsAsNil() {
        td.defaults.set(Data("garbage".utf8), forKey: "zap.pendingOutgoingTurn")
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
    }

    func testDeterministicRematchID() {
        let prior = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let a = UUID.deterministicRematchID(from: prior)
        XCTAssertEqual(a, UUID.deterministicRematchID(from: prior), "Both players must converge on one rematch id")
        XCTAssertNotEqual(a, prior)
        var ids = Set<UUID>()
        for _ in 0..<200 {
            let id = UUID.deterministicRematchID(from: UUID())
            ids.insert(id)
            let u = id.uuid
            XCTAssertEqual(u.6 >> 4, 4, "version nibble must be 4")
            XCTAssertEqual(u.8 & 0xC0, 0x80, "RFC 4122 variant bits")
        }
        XCTAssertEqual(ids.count, 200, "Distinct prior ids must yield distinct rematch ids")
    }
}

// MARK: - Landing state machine

final class IMessageTurnLogicTests: XCTestCase {
    typealias L = IMessageTurnLogic

    private func m(_ answers: Int, id: UUID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!,
                   lastDraw: Bool = false) -> Match {
        var match = Match(id: id, categoryID: "science", totalRounds: 3,
                          player1: Player(id: "p1", displayName: "You"), player2: Player(id: "p2", displayName: "Challenger"),
                          rangeSeed: 7, iMessageOriginatorId: "orig")
        for i in 0..<answers {
            let draw: (UInt64, [Int])? = (lastDraw && i == answers - 1) ? (match.gridSeed(round: i / 2), [0]) : nil
            match.recordAnswer(Fixtures.answer(true, pts: 1, round: i / 2, draw: draw), by: match.currentResponder)
        }
        return match
    }

    func testNoMatchIsNewChallenge() {
        XCTAssertEqual(L.landing(pending: nil, current: nil, viewerSlot: { _ in .one }),
                       .init(landing: .newChallenge, clearPending: false))
    }

    func testPendingTurnTakesPriority() {
        let pending = m(2)
        XCTAssertEqual(L.landing(pending: pending, current: m(1), viewerSlot: { _ in .one }),
                       .init(landing: .sendTurn(pending), clearPending: false))
        XCTAssertEqual(L.landing(pending: pending, current: nil, viewerSlot: { _ in .one }).landing, .sendTurn(pending))
        // Same progress (re-opened before sending) still offers Send, never a replay.
        XCTAssertEqual(L.landing(pending: pending, current: pending, viewerSlot: { $0.currentResponder }).landing, .sendTurn(pending))
    }

    func testPendingForADifferentMatchStillTakesPriority() {
        let pending = m(2, id: UUID())
        XCTAssertEqual(L.landing(pending: pending, current: m(5), viewerSlot: { _ in .one }).landing, .sendTurn(pending))
    }

    func testSupersededPendingIsClearedAndStateFallsThrough() {
        let pending = m(1)
        let current = m(2) // opponent answered after our pending turn
        let d = L.landing(pending: pending, current: current, viewerSlot: { _ in .one })
        XCTAssertTrue(d.clearPending)
        XCTAssertEqual(d.landing, .takeTurn(current, .one))
    }

    func testCompleteMatch() {
        let done = m(6)
        XCTAssertTrue(done.isComplete)
        XCTAssertEqual(L.landing(pending: nil, current: done, viewerSlot: { _ in .two }).landing, .complete(done))
    }

    func testOpponentDrawIsReplayedBeforeYourTurn() {
        let current = m(1, lastDraw: true) // p1 answered + drew; p2 to move
        XCTAssertEqual(current.currentResponder, .two)
        XCTAssertEqual(L.landing(pending: nil, current: current, viewerSlot: { _ in .two }).landing,
                       .watchOpponent(current, you: .two, opponent: .one))
    }

    func testTakeTurnVsWaiting() {
        let current = m(1) // no draw; p2 to move
        XCTAssertEqual(L.landing(pending: nil, current: current, viewerSlot: { _ in .two }).landing, .takeTurn(current, .two))
        XCTAssertEqual(L.landing(pending: nil, current: current, viewerSlot: { _ in .one }).landing, .waiting(current))
    }

    func testViewerSlot() {
        XCTAssertEqual(L.viewerSlot(originatorId: "abc", localId: "abc"), .one)
        XCTAssertEqual(L.viewerSlot(originatorId: "abc", localId: "xyz"), .two)
        XCTAssertEqual(L.viewerSlot(originatorId: nil, localId: "abc"), .two)
        XCTAssertEqual(L.viewerSlot(originatorId: "abc", localId: nil), .two)
    }

    func testPreferNewerNeverStepsBackward() {
        let older = m(1), newer = m(3)
        XCTAssertEqual(L.preferNewer(current: newer, incoming: older), newer)
        XCTAssertEqual(L.preferNewer(current: older, incoming: newer), newer)
        XCTAssertEqual(L.preferNewer(current: nil, incoming: older), older)
        let other = m(0, id: UUID())
        XCTAssertEqual(L.preferNewer(current: newer, incoming: other), other, "A different match always replaces")
    }
}
