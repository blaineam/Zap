import Foundation

public enum MatchOutcome: String, Codable, Sendable {
    case inProgress
    case player1Won
    case player2Won
    case tied
}

public enum PlayerSlot: String, Codable, Sendable, CaseIterable {
    case one, two
    public var opponent: PlayerSlot { self == .one ? .two : .one }
}

/// Sanity bounds for match data that arrives from another person (iMessage
/// bubble, Game Center turn data, realtime/relay frames). Anything outside
/// these is rejected so a hostile peer cannot crash, hang or exhaust memory.
public enum MatchLimits {
    /// Most rounds a match may declare (the app plays 7).
    public static let maxRounds = 25
    /// Largest plausible banked pot for one round (7 safe cards x 3 points) with headroom.
    public static let maxPot = 1_000
    /// Largest plausible per-answer award in any shipped version.
    public static let maxPointsAwarded = 10_000
    public static let maxStringLength = 256
    public static let maxDisplayNameLength = 64
}

/// Turn-based trivia match state. Both players answer the *same* questions in
/// the *same* order — derived deterministically from `categoryID` + `rangeSeed`
/// via `QuestionBank.questionOrder(for:)` — so neither client needs to ship the
/// question list to the other; only the answers + seed travel in the payload.
///
/// Turn model: players alternate answering. `currentResponder` owns the next
/// answer. A match has `totalRounds` questions *per player* (each player
/// answers the same N questions). The match ends when both players have
/// answered all rounds; the higher score wins.
public struct Match: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let categoryID: String
    public let rangeSeed: UInt64        // shared seed → identical question order on both clients
    public let totalRounds: Int         // questions per player
    public var player1: Player
    public var player2: Player
    public var currentResponder: PlayerSlot
    public var answersByPlayer: [PlayerSlot: [AnsweredQuestion]]
    public var outcome: MatchOutcome
    /// iMessage participant UUID of whoever originated the match (sender of
    /// the first bubble). The originator is always player1, anyone else is
    /// player2. Nil for Game Center / pass-and-play / legacy bubbles.
    public var iMessageOriginatorId: String?

    public init(
        id: UUID = UUID(),
        categoryID: String,
        totalRounds: Int = 7,
        player1: Player,
        player2: Player,
        rangeSeed: UInt64 = .random(in: .min ... .max),
        iMessageOriginatorId: String? = nil
    ) {
        self.id = id
        self.categoryID = categoryID
        self.totalRounds = totalRounds
        self.player1 = player1
        self.player2 = player2
        self.rangeSeed = rangeSeed
        self.currentResponder = .one
        self.answersByPlayer = [.one: [], .two: []]
        self.outcome = .inProgress
        self.iMessageOriginatorId = iMessageOriginatorId
    }

    // Custom Codable so older payloads (missing optional fields) still decode.
    private enum CodingKeys: String, CodingKey {
        case id, categoryID, rangeSeed, totalRounds, player1, player2
        case currentResponder, answersByPlayer, outcome, iMessageOriginatorId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.categoryID = try c.decode(String.self, forKey: .categoryID)
        self.rangeSeed = try c.decode(UInt64.self, forKey: .rangeSeed)
        let rounds = (try? c.decode(Int.self, forKey: .totalRounds)) ?? 7
        guard (1...MatchLimits.maxRounds).contains(rounds) else {
            throw DecodingError.dataCorruptedError(forKey: .totalRounds, in: c,
                                                   debugDescription: "totalRounds out of range")
        }
        self.totalRounds = rounds
        self.player1 = try c.decode(Player.self, forKey: .player1)
        self.player2 = try c.decode(Player.self, forKey: .player2)
        self.currentResponder = try c.decode(PlayerSlot.self, forKey: .currentResponder)
        self.answersByPlayer = try c.decode([PlayerSlot: [AnsweredQuestion]].self, forKey: .answersByPlayer)
        self.outcome = try c.decode(MatchOutcome.self, forKey: .outcome)
        self.iMessageOriginatorId = try c.decodeIfPresent(String.self, forKey: .iMessageOriginatorId)
        guard categoryID.utf8.count <= MatchLimits.maxStringLength,
              (iMessageOriginatorId?.utf8.count ?? 0) <= MatchLimits.maxStringLength,
              answersByPlayer.count <= PlayerSlot.allCases.count,
              answersByPlayer.values.allSatisfy({ $0.count <= MatchLimits.maxRounds }) else {
            throw DecodingError.dataCorruptedError(forKey: .answersByPlayer, in: c,
                                                   debugDescription: "match payload exceeds sanity bounds")
        }
    }

    // MARK: - Accessors

    public func player(at slot: PlayerSlot) -> Player {
        slot == .one ? player1 : player2
    }

    public func score(for slot: PlayerSlot) -> Int {
        answersByPlayer[slot]?.reduce(0) { $0 + $1.pointsAwarded } ?? 0
    }

    public func correctCount(for slot: PlayerSlot) -> Int {
        answersByPlayer[slot]?.filter(\.correct).count ?? 0
    }

    public func answersGiven(by slot: PlayerSlot) -> Int {
        answersByPlayer[slot]?.count ?? 0
    }

    /// Total answers across both players — a monotonic turn counter used by
    /// the iMessage anti-tamper bridge (replaces Pinline's `totalShots`).
    public var totalAnswers: Int {
        answersGiven(by: .one) + answersGiven(by: .two)
    }

    public var isComplete: Bool { outcome != .inProgress }

    /// Deterministic card-grid seed for a round's draw phase. Both players derive
    /// the identical board from the shared `rangeSeed`, so a replayed draw lands
    /// on the same cards on every device.
    public func gridSeed(round: Int) -> UInt64 { Match.gridSeed(rangeSeed: rangeSeed, round: round) }

    /// Same derivation without a `Match` instance (realtime computes grids from
    /// just the shared seed before a result `Match` exists).
    public static func gridSeed(rangeSeed: UInt64, round: Int) -> UInt64 {
        rangeSeed ^ (0xC7E6_A1B2_3D4F_5061 &* UInt64(round &+ 1))
    }

    // MARK: - Turn ownership (online + iMessage)

    /// Which slot the local player owns, by their Game Center / iMessage id.
    /// Returns nil for pass-and-play (player2 is the local sentinel) or before
    /// Game Center auth resolves.
    public func localPlayerSlot(matching localPlayerId: String) -> PlayerSlot? {
        if player1.id == localPlayerId { return .one }
        if player2.id == localPlayerId { return .two }
        return nil
    }

    /// True if it's the local player's turn to answer. Pass-and-play always
    /// returns true (the device holder is always the active player).
    public func isLocalTurn(localPlayerId: String) -> Bool {
        guard let slot = localPlayerSlot(matching: localPlayerId) else { return true }
        return slot == currentResponder
    }

    // MARK: - Mutation

    /// Record `responder`'s answer to their current round and advance the
    /// turn. The next responder is the player with fewer answers; when both
    /// have answered all rounds the match finalizes via `resolveOutcome()`.
    public mutating func recordAnswer(_ answer: AnsweredQuestion, by responder: PlayerSlot) {
        answersByPlayer[responder, default: []].append(answer)
        advanceTurn()
    }

    private mutating func advanceTurn() {
        let oneDone = answersGiven(by: .one) >= totalRounds
        let twoDone = answersGiven(by: .two) >= totalRounds
        if oneDone && twoDone {
            resolveOutcome()
            return
        }
        // Hand to whoever has answered fewer; tie-break to the opponent of the
        // last responder so play alternates naturally.
        if answersGiven(by: .one) <= answersGiven(by: .two), !oneDone {
            currentResponder = .one
        } else if !twoDone {
            currentResponder = .two
        } else {
            currentResponder = .one
        }
    }

    private mutating func resolveOutcome() {
        let s1 = score(for: .one)
        let s2 = score(for: .two)
        if s1 > s2 { outcome = .player1Won }
        else if s2 > s1 { outcome = .player2Won }
        else { outcome = .tied }
    }
}
