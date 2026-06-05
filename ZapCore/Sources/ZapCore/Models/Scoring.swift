import Foundation

/// Pure scoring rules for a Zap answer. Correct answers earn the question's
/// difficulty base points plus a speed bonus that decays linearly across the
/// answer window — answer instantly for the full bonus, run the clock for
/// none. Wrong / timed-out answers earn nothing. Deterministic so both
/// clients agree on every total.
public enum Scoring {
    /// Seconds a player has to answer one question.
    public static let answerWindowSeconds: Double = 15.0
    /// Max speed bonus stacked on top of base points for an instant answer.
    public static let maxSpeedBonus: Int = 100

    public static func points(
        correct: Bool,
        difficulty: Difficulty,
        secondsTaken: Double
    ) -> Int {
        guard correct else { return 0 }
        let clamped = max(0, min(answerWindowSeconds, secondsTaken))
        let fraction = 1.0 - (clamped / answerWindowSeconds) // 1.0 instant → 0.0 at buzzer
        let bonus = Int((Double(maxSpeedBonus) * fraction).rounded())
        return difficulty.basePoints + bonus
    }
}
