import XCTest
import GameKit
import ZapCore
@testable import Zap

/// The decisions two devices must reach independently and identically.
@MainActor
final class RealtimeDecisionTests: XCTestCase {
    typealias VM = RealtimeGameViewModel

    func testCorrectBeatsWrongRegardlessOfSpeed() {
        XCTAssertEqual(VM.raceVerdict(local: (true, 9.0), remote: (false, 0.5), isHost: false), .localDraws)
        XCTAssertEqual(VM.raceVerdict(local: (false, 0.5), remote: (true, 9.0), isHost: true), .remoteDraws)
    }

    func testFasterCorrectWins() {
        XCTAssertEqual(VM.raceVerdict(local: (true, 1.20), remote: (true, 1.21), isHost: false), .localDraws)
        XCTAssertEqual(VM.raceVerdict(local: (true, 3.0), remote: (true, 2.0), isHost: true), .remoteDraws)
    }

    func testExactTieGoesToHost() {
        XCTAssertEqual(VM.raceVerdict(local: (true, 2.0), remote: (true, 2.0), isHost: true), .localDraws)
        XCTAssertEqual(VM.raceVerdict(local: (true, 2.0), remote: (true, 2.0), isHost: false), .remoteDraws)
    }

    func testBothWrongNobodyDraws() {
        XCTAssertEqual(VM.raceVerdict(local: (false, 1), remote: (false, 2), isHost: true), .nobody)
        XCTAssertEqual(VM.raceVerdict(local: (false, 15), remote: (false, 15), isHost: false), .nobody)
    }

    func testBothDevicesReachComplementaryVerdicts() {
        let samples: [(Bool, Double)] = [(true, 1), (true, 2), (false, 1), (false, 3), (true, 2), (true, 14.99)]
        for a in samples {
            for b in samples {
                let host = VM.raceVerdict(local: a, remote: b, isHost: true)
                let guest = VM.raceVerdict(local: b, remote: a, isHost: false)
                switch host {
                case .localDraws: XCTAssertEqual(guest, .remoteDraws, "\(a) vs \(b)")
                case .remoteDraws: XCTAssertEqual(guest, .localDraws, "\(a) vs \(b)")
                case .nobody: XCTAssertEqual(guest, .nobody, "\(a) vs \(b)")
                }
            }
        }
    }

    func testChooserWinsCategoryMatrix() {
        XCTAssertEqual(VM.agreedCategory(local: "music", localChose: true, remote: "science", remoteChose: false), "music")
        XCTAssertEqual(VM.agreedCategory(local: "music", localChose: false, remote: "science", remoteChose: true), "science")
        XCTAssertEqual(VM.agreedCategory(local: "music", localChose: true, remote: "science", remoteChose: true), "music",
                       "Both chose → host's pick")
        XCTAssertEqual(VM.agreedCategory(local: "music", localChose: false, remote: "science", remoteChose: false), "music",
                       "Neither chose → host's pick")
        XCTAssertEqual(VM.agreedCategory(local: "music", localChose: false, remote: nil, remoteChose: true), "music")
    }

    func testHostIsMinimumId() {
        XCTAssertTrue(VM.isHost(localId: "A:1", otherIds: ["B:2"]))
        XCTAssertFalse(VM.isHost(localId: "B:2", otherIds: ["A:1"]))
        // Exactly one side of a pair is host.
        for (x, y) in [("T:9", "T:10"), ("G:abc", "G:abd"), ("z", "Z")] {
            XCTAssertNotEqual(VM.isHost(localId: x, otherIds: [y]), VM.isHost(localId: y, otherIds: [x]), "\(x)/\(y)")
        }
        // Before connection completes (no players yet) both would think they host —
        // which is exactly why the view model defers election.
        XCTAssertTrue(VM.isHost(localId: "B:2", otherIds: []))
    }

    private func build(isHost: Bool, local: [Int: VM.RoundAnswer], remote: [Int: VM.RoundAnswer],
                       lp: [Int: Int], rp: [Int: Int], ld: [Int: VM.RoundDraw], rd: [Int: VM.RoundDraw],
                       questions: [Question]) -> Match {
        VM.buildResultMatch(isHost: isHost, localPlayerId: isHost ? "A" : "B", localName: isHost ? "Ann" : "Ben",
                            opponentId: isHost ? "B" : "A", opponentName: isHost ? "Ben" : "Ann",
                            categoryID: "science", totalRounds: 3, seed: 0xCAFE, questions: questions,
                            localAnswers: local, remoteAnswers: remote, localPoints: lp, remotePoints: rp,
                            localDraws: ld, remoteDraws: rd)
    }

    func testResultMatchHostIsPlayer1AndBothDevicesAgree() {
        let qs = Fixtures.bank().matchQuestions(categoryID: "science", seed: 0xCAFE, count: 3)
        // Ann (host) wins r0 and draws 3; Ben wins r1 and busts; r2 both wrong.
        let ann: [Int: VM.RoundAnswer] = [0: (true, 1.0), 1: (true, 4.0), 2: (false, 2.0)]
        let ben: [Int: VM.RoundAnswer] = [0: (true, 2.0), 1: (true, 3.0), 2: (false, 5.0)]
        let annPts = [0: 3, 2: 0], benPts = [1: 0, 2: 0]
        let annDraws: [Int: VM.RoundDraw] = [0: ([0, 1], false)]
        let zapSlot = CardGrid(seed: Match.gridSeed(rangeSeed: 0xCAFE, round: 1)).cards.firstIndex(where: \.isZap)!
        let benDraws: [Int: VM.RoundDraw] = [1: ([zapSlot], true)]

        let onHost = build(isHost: true, local: ann, remote: ben, lp: annPts, rp: benPts, ld: annDraws, rd: benDraws, questions: qs)
        let onGuest = build(isHost: false, local: ben, remote: ann, lp: benPts, rp: annPts, ld: benDraws, rd: annDraws, questions: qs)

        for m in [onHost, onGuest] {
            XCTAssertEqual(m.player1.id, "A")
            XCTAssertEqual(m.player1.displayName, "Ann")
            XCTAssertEqual(m.player2.id, "B")
            XCTAssertEqual(m.player1.colorHex, "FFD400")
            XCTAssertEqual(m.player2.colorHex, "1FB6FF")
            XCTAssertEqual(m.score(for: .one), 3)
            XCTAssertEqual(m.score(for: .two), 0)
            XCTAssertEqual(m.outcome, .player1Won)
            XCTAssertEqual(m.answersByPlayer[.one]?.map(\.questionID), qs.map(\.id))
            // drawSeed only on rounds that were actually drawn.
            XCTAssertEqual(m.answersByPlayer[.one]?.map(\.drawSeed), [Match.gridSeed(rangeSeed: 0xCAFE, round: 0), nil, nil])
            XCTAssertEqual(m.answersByPlayer[.two]?.map(\.drawSeed), [nil, Match.gridSeed(rangeSeed: 0xCAFE, round: 1), nil])
            XCTAssertEqual(m.answersByPlayer[.two]?[1].drawnSlots, [zapSlot])
            XCTAssertEqual(m.answersByPlayer[.two]?[1].drawOutcome?.busted, true, "The replayed draw must bust on the same grid")
            XCTAssertEqual(m.answersByPlayer[.one]?.map(\.correct), [true, true, false])
        }
        XCTAssertEqual(onHost.answersByPlayer[.one]?.map(\.pointsAwarded), onGuest.answersByPlayer[.one]?.map(\.pointsAwarded))
        XCTAssertEqual(onHost.answersByPlayer[.two]?.map(\.secondsTaken), onGuest.answersByPlayer[.two]?.map(\.secondsTaken))
    }

    func testResultMatchTieAndMissingRounds() {
        // Opponent left after one round: their later rounds are simply absent.
        let m = build(isHost: false, local: [0: (true, 1), 1: (true, 1)], remote: [0: (true, 2)],
                      lp: [0: 2], rp: [0: 0], ld: [:], rd: [:], questions: [])
        XCTAssertEqual(m.answersByPlayer[.two]?.count, 2, "Guest (local) is player2")
        XCTAssertEqual(m.answersByPlayer[.one]?.count, 1)
        XCTAssertEqual(m.outcome, .player2Won)
        let tie = build(isHost: true, local: [0: (true, 1)], remote: [0: (true, 2)], lp: [0: 2], rp: [0: 2],
                        ld: [:], rd: [:], questions: [])
        XCTAssertEqual(tie.outcome, .tied)
    }
}

@MainActor
final class TurnBasedLogicTests: XCTestCase {

    func testSlotAssignmentIsSymmetricFromBothDevices() {
        let a = Player(id: "G:1000", displayName: "Ann"), b = Player(id: "G:2000", displayName: "Ben")
        let fromA = GameCenterManager.assignSlots(local: a, opponent: b)
        let fromB = GameCenterManager.assignSlots(local: b, opponent: a)
        XCTAssertEqual(fromA.player1.id, "G:1000")
        XCTAssertEqual(fromA.player2.id, "G:2000")
        XCTAssertEqual(fromA.player1, fromB.player1)
        XCTAssertEqual(fromA.player2, fromB.player2)
        XCTAssertEqual(fromA.player1.colorHex, "FFD400")
        XCTAssertEqual(fromA.player2.colorHex, "1FB6FF")
    }

    private func finished(_ outcome: MatchOutcome) -> Match {
        var m = Match(categoryID: "c", totalRounds: 1, player1: Player(id: "A", displayName: "A"),
                      player2: Player(id: "B", displayName: "B"), rangeSeed: 1)
        m.outcome = outcome
        return m
    }

    func testParticipantOutcomesFromBothDevices() {
        typealias O = GKTurnBasedMatch.Outcome
        let cases: [(MatchOutcome, O, O)] = [(.player1Won, .won, .lost), (.player2Won, .lost, .won), (.tied, .tied, .tied)]
        for (outcome, aExpected, bExpected) in cases {
            let m = finished(outcome)
            for localId in ["A", "B"] { // whichever device ends the match must report the same thing
                XCTAssertEqual(GameCenterManager.participantOutcome(match: m, localId: localId, participantId: "A"), aExpected,
                               "\(outcome) reported by \(localId) for A")
                XCTAssertEqual(GameCenterManager.participantOutcome(match: m, localId: localId, participantId: "B"), bExpected,
                               "\(outcome) reported by \(localId) for B")
            }
        }
    }
}
