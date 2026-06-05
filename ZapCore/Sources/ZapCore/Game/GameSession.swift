import Foundation

/// Pure, UI-free driver for one trivia match. Wraps a `Match` + the
/// deterministic question list derived from its category + seed, and exposes
/// the current question for the active responder plus an answer-submission
/// mutation. Shared by the main app's game view model AND the iMessage
/// extension's in-bubble turn, so scoring + turn advancement are identical
/// everywhere.
public struct GameSession: Equatable {
    public let questions: [Question]   // ordered, length == match.totalRounds (wrapped if needed)
    public private(set) var match: Match

    public init(match: Match, bank: QuestionBank) {
        self.match = match
        self.questions = bank.matchQuestions(
            categoryID: match.categoryID,
            seed: match.rangeSeed,
            count: match.totalRounds
        )
    }

    /// Resume a session from a match whose question list you already resolved
    /// (e.g. reconstructed in the extension without a full bank).
    public init(match: Match, questions: [Question]) {
        self.match = match
        self.questions = questions
    }

    public func question(round: Int) -> Question? {
        guard round >= 0, round < questions.count else { return nil }
        return questions[round]
    }

    /// The round the active responder is on — their next unanswered question.
    public var currentRound: Int {
        match.answersGiven(by: match.currentResponder)
    }

    public var currentQuestion: Question? {
        question(round: currentRound)
    }

    /// Did the active responder already finish all their rounds?
    public var responderFinished: Bool {
        match.answersGiven(by: match.currentResponder) >= match.totalRounds
    }

    public var isComplete: Bool { match.isComplete }

    /// Submit the active responder's answer. `answerIndex < 0` is a timeout.
    /// Returns the recorded `AnsweredQuestion` (for the UI's reveal + juice).
    @discardableResult
    public mutating func submit(answerIndex: Int, secondsTaken: Double) -> AnsweredQuestion? {
        guard let q = currentQuestion else { return nil }
        let responder = match.currentResponder
        let correct = answerIndex == q.correctIndex
        let pts = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: secondsTaken)
        let answer = AnsweredQuestion(
            questionID: q.id,
            roundIndex: currentRound,
            chosenIndex: answerIndex,
            correct: correct,
            secondsTaken: secondsTaken,
            pointsAwarded: pts
        )
        match.recordAnswer(answer, by: responder)
        return answer
    }
}
