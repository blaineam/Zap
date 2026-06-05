import Foundation

/// A player's answer to one question in a match. Carries enough to re-score
/// and re-render the round on the other client without re-deriving anything:
/// which question (by id + round index), what they picked, whether it was
/// right, and how fast — speed feeds the score bonus and the Zap juice.
public struct AnsweredQuestion: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID { questionID }
    public let questionID: UUID
    public let roundIndex: Int
    public let chosenIndex: Int       // -1 == timed out / no answer
    public let correct: Bool
    public let secondsTaken: Double
    public let pointsAwarded: Int

    public init(
        questionID: UUID,
        roundIndex: Int,
        chosenIndex: Int,
        correct: Bool,
        secondsTaken: Double,
        pointsAwarded: Int
    ) {
        self.questionID = questionID
        self.roundIndex = roundIndex
        self.chosenIndex = chosenIndex
        self.correct = correct
        self.secondsTaken = secondsTaken
        self.pointsAwarded = pointsAwarded
    }

    public var timedOut: Bool { chosenIndex < 0 }
}
