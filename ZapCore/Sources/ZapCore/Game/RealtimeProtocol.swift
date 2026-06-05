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
    /// Host → guest: who won the trivia race for `round` (first correct answer).
    /// The loser is locked out and watches. The host is the single arbiter so
    /// both clients agree without relying on un-synced reaction clocks.
    case winner(round: Int, winner: PlayerSlot)
    /// Host → guest: nobody answered `round` correctly — no draw this round.
    case noDraw(round: Int)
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

    public static func decode(_ data: Data) -> RealtimeMessage? {
        try? JSONDecoder().decode(RealtimeMessage.self, from: data)
    }
}
