import Foundation
import GameKit
import ZapCore
@testable import Zap

/// A `GKPlayer` with a fixed identity (no Game Center account needed).
final class FakeGKPlayer: GKPlayer {
    private let fakeID: String
    private let fakeName: String
    init(id: String, name: String) {
        fakeID = id; fakeName = name
        super.init()
    }
    override var gamePlayerID: String { fakeID }
    override var displayName: String { fakeName }
}

/// A live `GKMatch` that never touches the network: it records what the view
/// model sends and lets the test drive the delegate callbacks.
final class FakeGKMatch: GKMatch {
    var fakePlayers: [GKPlayer]
    var fakeExpected: Int
    private(set) var sent: [RealtimeMessage] = []
    private(set) var disconnectCount = 0

    init(opponents: [GKPlayer] = [FakeGKPlayer(id: "b-opp", name: "Bea")], expected: Int = 0) {
        fakePlayers = opponents
        fakeExpected = expected
        super.init()
    }
    override var players: [GKPlayer] { fakePlayers }
    override var expectedPlayerCount: Int { fakeExpected }
    override func sendData(toAllPlayers data: Data, with mode: GKMatch.SendDataMode) throws {
        if let m = RealtimeMessage.decode(data) { sent.append(m) }
    }
    override func disconnect() { disconnectCount += 1 }

    func sentMessages<T>(_ pick: (RealtimeMessage) -> T?) -> [T] { sent.compactMap(pick) }
}

final class FakeGKParticipant: GKTurnBasedParticipant {
    private let fakePlayer: GKPlayer?
    private var outcome: GKTurnBasedMatch.Outcome = .none
    init(player: GKPlayer?) { fakePlayer = player; super.init() }
    override var player: GKPlayer? { fakePlayer }
    override var matchOutcome: GKTurnBasedMatch.Outcome {
        get { outcome }
        set { outcome = newValue }
    }
}

/// A `GKTurnBasedMatch` that records the turn calls instead of hitting Game Center.
final class FakeGKTurnMatch: GKTurnBasedMatch {
    var fakeID: String
    var fakeData: Data?
    var fakeParticipants: [GKTurnBasedParticipant]
    private(set) var savedTurns: [Data] = []
    private(set) var endedTurns: [(next: [GKTurnBasedParticipant], data: Data)] = []
    private(set) var endedMatches: [Data] = []
    private(set) var quitOutOfTurn = 0

    init(id: String = "gk-1", data: Data? = nil, participants: [GKTurnBasedParticipant]) {
        fakeID = id; fakeData = data; fakeParticipants = participants
        super.init()
    }
    override var matchID: String { fakeID }
    override var matchData: Data? { fakeData }
    override var participants: [GKTurnBasedParticipant] { fakeParticipants }

    override func saveCurrentTurn(withMatch matchData: Data) async throws { savedTurns.append(matchData) }
    override func endTurn(withNextParticipants nextParticipants: [GKTurnBasedParticipant], turnTimeout timeout: TimeInterval, match matchData: Data) async throws {
        endedTurns.append((nextParticipants, matchData))
    }
    override var status: GKTurnBasedMatch.Status { .open }
    override var currentParticipant: GKTurnBasedParticipant? { nil }
    override func participantQuitOutOfTurn(with matchOutcome: GKTurnBasedMatch.Outcome) async throws { quitOutOfTurn += 1 }
    override func endMatchInTurn(withMatch matchData: Data) async throws { endedMatches.append(matchData) }
}
