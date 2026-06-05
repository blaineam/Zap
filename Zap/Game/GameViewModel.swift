import SwiftUI
import Combine
import ZapCore

/// Drives a single LOCAL match (Solo or Pass N' Play): question timing, answer
/// reveal, score, pass-and-play handoff, and end-of-match resolution.
///
/// Turn model is explicit here (NOT the alternating `Match.advanceTurn`, which
/// is for per-question online/iMessage play):
///   • **Solo** — one player answers `totalRounds` distinct questions in order.
///   • **Pass N' Play** — player one answers all `totalRounds`, a privacy
///     handoff, then player two answers the same `totalRounds`; higher score wins.
/// Each player indexes their OWN next question, so questions never repeat.
@MainActor
final class GameViewModel: ObservableObject {

    enum Phase: Equatable {
        case answering
        case revealing(AnsweredQuestion)
        case handoff(nextName: String)
        case finished
    }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var timeRemaining: Double = Scoring.answerWindowSeconds
    @Published private(set) var selectedIndex: Int?
    /// Whose block is being answered right now. Solo is always `.one`.
    @Published private(set) var activeSlot: PlayerSlot = .one

    let config: GameConfig
    let questions: [Question]
    let effects = ZapEffectsController()
    private let sound = SoundManager.shared

    private var ticker: AnyCancellable?
    private var questionStart = Date()

    init(config: GameConfig, bank: QuestionBank) {
        self.config = config
        let p1 = Player.localGuest
        let p2 = config.mode == .passAndPlay ? Player.localChallenger : Player.localGuest
        self.match = Match(
            categoryID: config.categoryID,
            totalRounds: config.totalRounds,
            player1: p1,
            player2: p2,
            rangeSeed: config.seed
        )
        // `totalRounds` distinct questions, deterministic from category + seed.
        self.questions = bank.matchQuestions(categoryID: config.categoryID, seed: config.seed, count: config.totalRounds)
        startQuestion()
    }

    // MARK: - Derived UI state

    /// Index of the active player's current question = how many they've answered.
    private var activeIndex: Int { match.answersGiven(by: activeSlot) }
    var currentQuestion: Question? { activeIndex < questions.count ? questions[activeIndex] : nil }
    var responderSlot: PlayerSlot { activeSlot }
    var responderName: String { match.player(at: activeSlot).displayName }
    var responderColor: Color { Color(hex: match.player(at: activeSlot).colorHex) }
    var roundNumber: Int { min(activeIndex + 1, config.totalRounds) }

    // MARK: - Question lifecycle

    private func startQuestion() {
        guard currentQuestion != nil else { finishActiveBlock(); return }
        selectedIndex = nil
        timeRemaining = Scoring.answerWindowSeconds
        questionStart = Date()
        phase = .answering
        startTicker()
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }
    private func stopTicker() { ticker?.cancel(); ticker = nil }

    private func tick() {
        guard case .answering = phase else { return }
        timeRemaining = max(0, Scoring.answerWindowSeconds - Date().timeIntervalSince(questionStart))
        if timeRemaining <= 0 { answer(index: -1) }
    }

    // MARK: - Answering

    func answer(index: Int) {
        guard case .answering = phase, let q = currentQuestion else { return }
        stopTicker()
        selectedIndex = index >= 0 ? index : nil
        let elapsed = Date().timeIntervalSince(questionStart)
        let correct = index == q.correctIndex
        let pts = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: elapsed)
        let answer = AnsweredQuestion(questionID: q.id, roundIndex: activeIndex, chosenIndex: index,
                                      correct: correct, secondsTaken: elapsed, pointsAwarded: pts)

        if correct {
            sound.play(.correct); sound.haptic(success: true)
            effects.correct(color: responderColor)
        } else {
            sound.play(.wrong); sound.haptic(success: false)
            effects.wrong()
        }

        // Show the reveal on the QUESTION JUST ANSWERED. We do NOT record into
        // the match yet — recording advances `answersGiven`, which `currentQuestion`
        // is derived from, and would flip the tiles to the next question mid-reveal.
        // Record only after the reveal window, then move on.
        phase = .revealing(answer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self else { return }
            self.match.recordAnswer(answer, by: self.activeSlot)
            self.advanceAfterReveal()
        }
    }

    private func advanceAfterReveal() {
        // More questions left in this player's block? Continue with same slot.
        if activeIndex < config.totalRounds {
            startQuestion()
        } else {
            finishActiveBlock()
        }
    }

    private func finishActiveBlock() {
        if config.mode == .passAndPlay, activeSlot == .one {
            // Hand off to player two for their block.
            activeSlot = .two
            phase = .handoff(nextName: match.player(at: .two).displayName)
        } else {
            finishMatch()
        }
    }

    private func finishMatch() {
        // Resolve a real outcome for the results screen.
        if config.mode == .passAndPlay {
            let s1 = match.score(for: .one), s2 = match.score(for: .two)
            match.outcome = s1 > s2 ? .player1Won : (s2 > s1 ? .player2Won : .tied)
        } else {
            match.outcome = .player1Won // solo: just marks the match complete
        }
        phase = .finished
        sound.play(.zap)
        // Record stats + Game Center achievements for the device owner (slot one).
        AchievementsManager.shared.recordCompletedMatch(
            localSlot: .one, match: match, isVersus: config.mode == .passAndPlay)
    }

    /// Called from the handoff screen's "I'm ready" button.
    func continueAfterHandoff() { startQuestion() }

    deinit { ticker?.cancel() }
}
