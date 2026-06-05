import Foundation

/// A single trivia question. Stored in category packs (JSON) and delivered
/// over-the-air. `answers[correctIndex]` is the right choice. Packs are
/// authored so `answers.count == 4`, but the model tolerates 2–4 for
/// True/False imports from OpenTDB.
public struct Question: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: UUID
    public let categoryID: String
    public let prompt: String
    public let answers: [String]
    public let correctIndex: Int
    public let difficulty: Difficulty

    public init(
        id: UUID = UUID(),
        categoryID: String,
        prompt: String,
        answers: [String],
        correctIndex: Int,
        difficulty: Difficulty = .medium
    ) {
        self.id = id
        self.categoryID = categoryID
        self.prompt = prompt
        self.answers = answers
        self.correctIndex = correctIndex
        self.difficulty = difficulty
    }

    /// Validity gate used by the pack loader + the content-build tool's Swift
    /// mirror: a usable question has a non-empty prompt, 2–4 answers, and a
    /// `correctIndex` inside that range.
    public var isValid: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && answers.count >= 2 && answers.count <= 4
            && correctIndex >= 0 && correctIndex < answers.count
            && answers.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var correctAnswer: String { answers[correctIndex] }
}

/// One category's worth of questions plus its pack version. The version is
/// what the OTA updater compares against the manifest to decide whether to
/// download a newer pack.
public struct QuestionPack: Codable, Sendable, Equatable {
    public let category: TriviaCategory
    public let version: Int
    public let questions: [Question]

    public init(category: TriviaCategory, version: Int, questions: [Question]) {
        self.category = category
        self.version = version
        self.questions = questions
    }

    public var validQuestions: [Question] { questions.filter(\.isValid) }
}
