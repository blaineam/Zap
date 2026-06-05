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

public extension UUID {
    /// A deterministic 64-bit value derived from the UUID's bytes (FNV-1a).
    /// Unlike `hashValue` (randomized per process), this is stable across
    /// devices, so two clients can derive the same per-question randomness.
    var stableSeed64: UInt64 {
        let b = uuid
        let bytes = [b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7, b.8, b.9, b.10, b.11, b.12, b.13, b.14, b.15]
        var h: UInt64 = 0xcbf2_9ce4_8422_2325            // FNV-1a 64-bit offset basis
        for byte in bytes { h = (h ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return h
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
