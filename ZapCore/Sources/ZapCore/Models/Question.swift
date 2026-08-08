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

    /// A copy with the answers shuffled deterministically by `seed`, with
    /// `correctIndex` remapped to the correct answer's new slot. Same seed →
    /// same order on every device (fair in versus play), but the correct answer
    /// no longer sits in a predictable position regardless of how the pack was
    /// authored (e.g. correct-answer-first). Shuffles index positions so
    /// duplicate answer strings can't be mis-mapped.
    public func shufflingAnswers(seed: UInt64) -> Question {
        guard answers.count > 1 else { return self }
        var rng = SeededRNG(seed: seed)
        let order = Array(answers.indices).seededShuffled(using: &rng)   // permutation
        let newAnswers = order.map { answers[$0] }
        let newCorrect = order.firstIndex(of: correctIndex) ?? 0
        return Question(id: id, categoryID: categoryID, prompt: prompt,
                        answers: newAnswers, correctIndex: newCorrect, difficulty: difficulty)
    }
}

/// One category's worth of questions plus its pack version. The version is
/// what the OTA updater compares against the manifest to decide whether to
/// download a newer pack.
///
/// `language` is the BCP-47 code of a translated pack (e.g. "de", "pt-BR",
/// "zh-Hans"); `nil` means the base English pack. Translated packs carry the
/// SAME question ids / `correctIndex` / answer order as their base pack, so a
/// seeded match order and the per-question answer shuffle stay identical
/// across devices playing in different languages.
public struct QuestionPack: Codable, Sendable, Equatable {
    public let category: TriviaCategory
    public let version: Int
    public let questions: [Question]
    public let language: String?

    public init(category: TriviaCategory, version: Int, questions: [Question], language: String? = nil) {
        self.category = category
        self.version = version
        self.questions = questions
        self.language = language
    }

    public var validQuestions: [Question] { questions.filter(\.isValid) }

    /// Normalized language key used for pack selection ("en" for base packs).
    public var languageKey: String { ContentLanguage.normalize(language ?? "en") }
}
