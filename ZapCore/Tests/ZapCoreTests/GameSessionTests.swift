import XCTest
@testable import ZapCore

/// Hermetic tests for `GameSession` — the pure match driver shared by the
/// app's game view model and the iMessage extension. Was 0% covered before
/// these; it owns turn indexing, answer recording, and scoring hand-off.
final class GameSessionTests: XCTestCase {

    private func makeBank(categoryID: String = "cat", count: Int = 40) -> QuestionBank {
        let cat = TriviaCategory(id: categoryID, title: "Cat", symbol: "star", accentHex: "FFF")
        let qs = (0..<count).map {
            Question(categoryID: categoryID, prompt: "Q\($0)", answers: ["right", "w1", "w2", "w3"], correctIndex: 0)
        }
        return QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
    }

    func testSessionDerivesDeterministicQuestionListFromBank() {
        let bank = makeBank()
        let match = Match(categoryID: "cat", totalRounds: 7,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 4242)
        let session = GameSession(match: match, bank: bank)

        XCTAssertEqual(session.questions.count, 7)
        XCTAssertEqual(
            session.questions.map(\.id),
            bank.matchQuestions(categoryID: "cat", seed: 4242, count: 7).map(\.id),
            "Session must derive the exact list both clients derive from category+seed"
        )
        // Bounds: question(round:) is nil outside [0, count)
        XCTAssertNil(session.question(round: -1))
        XCTAssertNil(session.question(round: 7))
        XCTAssertEqual(session.currentRound, 0)
        XCTAssertEqual(session.currentQuestion?.id, session.questions[0].id)
        XCTAssertFalse(session.responderFinished)
        XCTAssertFalse(session.isComplete)
    }

    func testResumeInitUsesProvidedQuestions() {
        let bank = makeBank()
        let match = Match(categoryID: "cat", totalRounds: 3,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 9)
        let resolved = bank.matchQuestions(categoryID: "cat", seed: 9, count: 3)
        let session = GameSession(match: match, questions: resolved)

        XCTAssertEqual(session.questions.map(\.id), resolved.map(\.id))
        XCTAssertEqual(session.currentQuestion?.id, resolved[0].id)
    }

    func testSubmitCorrectAnswerScoresRecordsAndAdvances() {
        let bank = makeBank()
        let match = Match(categoryID: "cat", totalRounds: 7,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 1)
        var session = GameSession(match: match, bank: bank)
        let q = session.currentQuestion!

        let answer = session.submit(answerIndex: q.correctIndex, secondsTaken: 0.5)

        XCTAssertNotNil(answer)
        XCTAssertTrue(answer!.correct)
        XCTAssertEqual(answer!.roundIndex, 0)
        XCTAssertEqual(answer!.questionID, q.id)
        XCTAssertEqual(
            answer!.pointsAwarded,
            Scoring.points(correct: true, difficulty: q.difficulty, secondsTaken: 0.5),
            "Session must award exactly what Scoring computes"
        )
        XCTAssertEqual(session.match.totalAnswers, 1, "Answer must be recorded on the match")
    }

    func testTimeoutSubmissionIsIncorrectAndScoresZero() {
        let bank = makeBank()
        let match = Match(categoryID: "cat", totalRounds: 7,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 2)
        var session = GameSession(match: match, bank: bank)

        let answer = session.submit(answerIndex: -1, secondsTaken: 10)

        XCTAssertNotNil(answer)
        XCTAssertFalse(answer!.correct)
        XCTAssertEqual(answer!.chosenIndex, -1)
        XCTAssertEqual(answer!.pointsAwarded, 0)
    }

    func testFullPlaythroughAlternatesTurnsAndCompletes() {
        let bank = makeBank()
        let match = Match(categoryID: "cat", totalRounds: 3,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 77)
        var session = GameSession(match: match, bank: bank)

        var submissions = 0
        while !session.isComplete {
            XCTAssertFalse(session.responderFinished,
                           "Active responder must always have a question while in progress")
            let q = session.currentQuestion
            XCTAssertNotNil(q)
            // Player one answers correctly, player two always times out.
            let idx = session.match.currentResponder == .one ? q!.correctIndex : -1
            XCTAssertNotNil(session.submit(answerIndex: idx, secondsTaken: 1))
            submissions += 1
            XCTAssertLessThanOrEqual(submissions, 6, "3 rounds x 2 players = 6 answers max")
        }

        XCTAssertEqual(submissions, 6)
        XCTAssertTrue(session.isComplete)
        XCTAssertTrue(session.responderFinished)
        XCTAssertNil(session.currentQuestion, "No question past the final round")
        // Submitting after completion is a no-op returning nil.
        XCTAssertNil(session.submit(answerIndex: 0, secondsTaken: 1))
    }

    // MARK: - ContentManifest (public-init construction + Codable stability)

    func testContentManifestRoundTripsThroughPublicInit() throws {
        let manifest = ContentManifest(
            version: 3,
            generatedAt: "2026-06-11T00:00:00Z",
            packs: [
                .init(categoryID: "science", version: 2, url: "packs/science.json",
                      sha256: "abc123", questionCount: 120)
            ]
        )
        let decoded = try JSONDecoder().decode(
            ContentManifest.self, from: JSONEncoder().encode(manifest))

        XCTAssertEqual(decoded, manifest)
        XCTAssertEqual(decoded.packs.first?.id, "science", "PackRef.id must be its categoryID")
    }
}
