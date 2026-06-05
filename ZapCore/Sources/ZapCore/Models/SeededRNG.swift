import Foundation

/// Splitmix64 — small, fast, deterministic. Fine for game generation, not
/// for security. Given the same seed, `next()` produces the same stream on
/// every device, OS, and build — which is what lets two clients in an online
/// or iMessage match draw the *identical* question order from a shared seed.
public struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

public extension Array {
    /// Deterministic Fisher–Yates shuffle driven by a `SeededRNG`. Same seed
    /// + same input order → same output order, on any device. Used to order
    /// a category's questions identically for both players in a match.
    func seededShuffled(using rng: inout SeededRNG) -> [Element] {
        var copy = self
        guard copy.count > 1 else { return copy }
        for i in stride(from: copy.count - 1, to: 0, by: -1) {
            let j = Int(rng.next() % UInt64(i + 1))
            copy.swapAt(i, j)
        }
        return copy
    }
}
