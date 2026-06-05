import SwiftUI
import GameKit
import Combine
import ZapCore

/// Drives the local player's turn in an online (Game Center) match. On your
/// turn you answer ALL your remaining rounds, then the turn is handed to the
/// opponent in one `endTurn`. Both players answer the same questions (seeded
/// order) independently in their own turns.
@MainActor
final class OnlineGameViewModel: ObservableObject {

    enum Phase: Equatable {
        case answering
        case revealing(AnsweredQuestion)
        case waitingForOpponent
        case finished
    }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var timeRemaining: Double = Scoring.answerWindowSeconds
    @Published private(set) var selectedIndex: Int?

    let questions: [Question]
    let localSlot: PlayerSlot
    let effects = ZapEffectsController()

    private let gkMatch: GKTurnBasedMatch
    private let gameCenter: GameCenterManager
    private let sound = SoundManager.shared
    private var ticker: AnyCancellable?
    private var questionStart = Date()

    init(match: Match, gkMatch: GKTurnBasedMatch, bank: QuestionBank, gameCenter: GameCenterManager, localPlayerId: String) {
        self.match = match
        self.gkMatch = gkMatch
        self.gameCenter = gameCenter
        self.localSlot = match.localPlayerSlot(matching: localPlayerId) ?? .one
        self.questions = bank.matchQuestions(categoryID: match.categoryID, seed: match.rangeSeed, count: match.totalRounds)
        start()
    }

    var localRound: Int { match.answersGiven(by: localSlot) }
    var currentQuestion: Question? {
        guard localRound < questions.count else { return nil }
        return questions[localRound]
    }
    var localScore: Int { match.score(for: localSlot) }
    var opponentScore: Int { match.score(for: localSlot.opponent) }
    var opponentName: String { match.player(at: localSlot.opponent).displayName }
    var localColor: Color { Color(hex: match.player(at: localSlot).colorHex) }

    private func start() {
        if match.isComplete { phase = .finished; return }
        // Not our turn (opponent still to answer)? Show waiting.
        if match.answersGiven(by: localSlot) >= match.totalRounds {
            phase = .waitingForOpponent
            return
        }
        startQuestion()
    }

    private func startQuestion() {
        guard currentQuestion != nil else { endLocalTurn(); return }
        selectedIndex = nil
        timeRemaining = Scoring.answerWindowSeconds
        questionStart = Date()
        phase = .answering
        ticker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard case .answering = phase else { return }
        timeRemaining = max(0, Scoring.answerWindowSeconds - Date().timeIntervalSince(questionStart))
        if timeRemaining <= 0 { answer(index: -1) }
    }

    func answer(index: Int) {
        guard case .answering = phase, let q = currentQuestion else { return }
        ticker?.cancel()
        selectedIndex = index >= 0 ? index : nil
        let elapsed = Date().timeIntervalSince(questionStart)
        let correct = index == q.correctIndex
        let pts = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: elapsed)
        let answer = AnsweredQuestion(questionID: q.id, roundIndex: localRound, chosenIndex: index,
                                      correct: correct, secondsTaken: elapsed, pointsAwarded: pts)
        if correct { sound.play(.correct); sound.haptic(success: true); effects.correct(color: localColor) }
        else { sound.play(.wrong); sound.haptic(success: false); effects.wrong() }

        // Record AFTER the reveal — recording advances `localRound`, which
        // `currentQuestion` derives from, so recording now would flip the tiles
        // to the next question mid-reveal and mis-highlight it.
        phase = .revealing(answer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self else { return }
            self.match.recordAnswer(answer, by: self.localSlot)
            if self.match.answersGiven(by: self.localSlot) >= self.match.totalRounds {
                self.endLocalTurn()
            } else {
                self.startQuestion()
            }
        }
    }

    private func endLocalTurn() {
        // Make sure the opponent is the next responder when they open, unless
        // the match just resolved (both finished).
        if !match.isComplete { match.currentResponder = localSlot.opponent }
        phase = match.isComplete ? .finished : .waitingForOpponent
        Task {
            do {
                try await gameCenter.endTurn(gkMatch, match: match)
                if match.isComplete {
                    // Turn-based online is head-to-head → a win goes to Most Wins.
                    if (match.outcome == .player1Won && localSlot == .one) ||
                       (match.outcome == .player2Won && localSlot == .two) {
                        await gameCenter.submitWin()
                    }
                    AchievementsManager.shared.recordCompletedMatch(
                        localSlot: localSlot, match: match, isVersus: true)
                }
            } catch {
                // Surface minimally; the match stays recoverable from GC state.
            }
        }
    }

    var isRevealing: Bool { if case .revealing = phase { return true }; return false }
}
