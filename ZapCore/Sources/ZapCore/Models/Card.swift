import Foundation

/// A single face-down card on the Zap grid: a point value (1/2/3) or a Zap.
/// Drawing a Zap busts your round (you bank nothing). This is the heart of
/// Zap's press-your-luck mechanic — "trivia meets blackjack" (design: Marty Buck).
public enum Card: Codable, Sendable, Equatable {
    case points(Int)   // 1, 2, or 3
    case zap

    public var value: Int { if case .points(let v) = self { return v } else { return 0 } }
    public var isZap: Bool { if case .zap = self { return true } else { return false } }

    // Compact Codable: "z" for a Zap, the number otherwise.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self), s == "z" { self = .zap }
        else { self = .points(try c.decode(Int.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .zap: try c.encode("z")
        case .points(let v): try c.encode(v)
        }
    }
}

/// The shared 3×3 grid for one draw phase: nine face-down cards — seven point
/// cards (1/2/3) and **exactly two Zaps** — placed in a deterministic, seeded
/// order so both players in a match see the identical board. A fresh grid is
/// reshuffled for every draw phase, so placement is always a surprise.
///
/// The grid is generated purely from a seed; the *gameplay* is the ordered list
/// of slots a player flips before they lock (or bust on a Zap). Storing the seed
/// + flipped slots lets the opponent replay the exact draw — animation and all.
public struct CardGrid: Codable, Sendable, Equatable {
    public static let size = 9
    public static let zapCount = 2
    public static let safeCount = size - zapCount   // 7

    public let seed: UInt64
    public let cards: [Card]   // index == display slot (0...8)

    public init(seed: UInt64) {
        self.seed = seed
        self.cards = CardGrid.generate(seed: seed)
    }

    static func generate(seed: UInt64) -> [Card] {
        var rng = SeededRNG(seed: seed)
        var deck: [Card] = []
        for _ in 0..<safeCount { deck.append(.points(Int(rng.next() % 3) + 1)) } // 1/2/3
        for _ in 0..<zapCount { deck.append(.zap) }
        return deck.seededShuffled(using: &rng)
    }

    /// Out-of-range slots (only reachable from a hostile peer's frame) read as
    /// a harmless 0-point card instead of trapping on the array subscript.
    public func card(at slot: Int) -> Card { cards.indices.contains(slot) ? cards[slot] : .points(0) }

    /// Resolve a press-your-luck draw: the ordered `slots` a player flipped.
    /// Walk them in order, banking points until a Zap busts the round.
    public func outcome(drawn slots: [Int]) -> DrawOutcome {
        var pot = 0, streak = 0, busted = false
        for s in slots {
            guard s >= 0, s < cards.count else { continue }
            if cards[s].isZap { busted = true; break }
            pot += cards[s].value
            streak += 1
        }
        let cleared = !busted && streak >= CardGrid.safeCount
        return DrawOutcome(pot: busted ? 0 : pot, streak: streak, busted: busted, cleared: cleared)
    }
}

/// The result of one press-your-luck draw phase.
public struct DrawOutcome: Sendable, Equatable {
    public let pot: Int        // points banked (0 if busted)
    public let streak: Int     // safe cards flipped before lock/bust
    public let busted: Bool    // hit a Zap
    public let cleared: Bool   // flipped every safe card without busting
    public init(pot: Int, streak: Int, busted: Bool, cleared: Bool) {
        self.pot = pot; self.streak = streak; self.busted = busted; self.cleared = cleared
    }
}
