import Foundation

/// Messages exchanged over a real-time `GKMatch` data channel. The host (the
/// player with the lexically-smaller game id) picks the category + seed and
/// sends `.config`; both clients then derive the identical seeded question
/// order and play in lockstep, exchanging one `.answer` per round.
public enum RealtimeMessage: Codable, Sendable, Equatable {
    /// Host → guest at match start: the agreed game parameters.
    case config(categoryID: String, seed: UInt64, totalRounds: Int)
    /// Either player → other after answering (or timing out) round `round`.
    case answer(round: Int, correct: Bool, points: Int, seconds: Double)
    /// Race winner → other: each card they flip, the instant they flip it, so
    /// the opponent can watch the draw live.
    case flip(round: Int, slot: Int)
    /// Race winner → other: the press-your-luck draw they made for `round`
    /// (slots flipped in order; whether it busted on a Zap; the banked pot).
    case draw(round: Int, slots: [Int], busted: Bool, pot: Int)
    /// Sent to request a rematch with the same opponent.
    case rematch
    /// Presence + this player's category preference. `chose` is true if they
    /// actively picked it (started the match) vs. just joined an invite — the
    /// chooser's category wins, regardless of who ends up host.
    case hello(name: String, category: String, chose: Bool)

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// Largest frame accepted from the peer. The biggest real message (a `.draw`
    /// with nine slots, or a `.config` with a long category id) is a few hundred
    /// bytes; anything bigger is hostile and is dropped before it is parsed.
    public static let maxFrameBytes = 4_096

    public static func decode(_ data: Data) -> RealtimeMessage? {
        guard data.count <= maxFrameBytes else { return nil }
        return try? JSONDecoder().decode(RealtimeMessage.self, from: data)
    }
}
