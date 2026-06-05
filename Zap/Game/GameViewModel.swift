import SwiftUI
import Combine
import ZapCore

/// Drives a single LOCAL match (Solo or Pass N' Play): question timing, answer
/// reveal, score, pass-and-play handoff, and end-of-match resolution. Online /
/// iMessage matches reuse `GameSession` directly with their own turn plumbing.
@MainActor
final class GameViewModel: ObservableObject {

    enum Phase: Equatable {
        case answering
        case revealing(AnsweredQuestion)
        case handoff(nextName: String)
        case finished
    }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var session: GameSession
    @Published private(set) var timeRemaining: Double = Scoring.answerWindowSeconds
    @Published private(set) var selectedIndex: Int? = nil

    let config: GameConfig
    private let sound = SoundManager.shared
    let effects = ZapEffectsController()

    private var ticker: AnyCancellable?
    private var questionStart = Date()

    init(config: GameConfig, bank: QuestionBank) {
        self.config = config
        let p1 = Player.localGuest
        let p2 = config.mode == .passAndPlay ? Player.localChallenger : Player.localGuest
        let match = Match(
            categoryID: config.categoryID,
            totalRounds: config.totalRounds,
            player1: p1,
            player2: p2,
            rangeSeed: config.seed
        )
        self.session = GameSession(match: match, bank: bank)
        startQuestion()
    }

    // MARK: - Derived UI state

    var match: Match { session.match }
    var currentQuestion: Question? { session.currentQuestion }
    var responderSlot: PlayerSlot { session.match.currentResponder }
    var responderName: String { session.match.player(at: responderSlot).displayName }
    var responderColor: Color { Color(hex: session.match.player(at: responderSlot).colorHex) }
    var roundNumber: Int { min(session.currentRound + 1, config.totalRounds) }
    var progress: Double {
        Double(session.match.totalAnswers) / Double(config.totalRounds * (config.mode == .passAndPlay ? 2 : 1))
    }

    // MARK: - Question lifecycle

    private func startQuestion() {
        guard !session.isComplete, session.currentQuestion != nil else {
            phase = .finished
            stopTicker()
            return
        }
        selectedIndex = nil
        timeRemaining = Scoring.answerWindowSeconds
        questionStart = Date()
        phase = .answering
        startTicker()
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.publish(every: 0.05, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    private func tick() {
        guard case .answering = phase else { return }
        timeRemaining = max(0, Scoring.answerWindowSeconds - Date().timeIntervalSince(questionStart))
        if timeRemaining <= 0 {
            answer(index: -1) // timeout
        }
    }

    // MARK: - Answering

    func answer(index: Int) {
        guard case .answering = phase, let question = currentQuestion else { return }
        stopTicker()
        selectedIndex = index >= 0 ? index : nil
        let elapsed = Date().timeIntervalSince(questionStart)
        let priorResponder = responderSlot
        guard let recorded = session.submit(answerIndex: index, secondsTaken: elapsed) else { return }

        // Juice: sound, haptics, lightning.
        if recorded.correct {
            sound.play(.correct)
            sound.haptic(success: true)
            effects.correct(color: Color(hex: match.player(at: priorResponder).colorHex))
        } else {
            sound.play(.wrong)
            sound.haptic(success: false)
            effects.wrong()
        }
        _ = question

        phase = .revealing(recorded)
        // Hold the reveal so the player sees the right answer + their score.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.advanceAfterReveal(priorResponder: priorResponder)
        }
    }

    private func advanceAfterReveal(priorResponder: PlayerSlot) {
        if session.isComplete {
            phase = .finished
            sound.play(.zap)
            return
        }
        // Pass-and-play handoff when control moves to the other human.
        if config.mode == .passAndPlay, session.match.currentResponder != priorResponder {
            phase = .handoff(nextName: session.match.player(at: session.match.currentResponder).displayName)
            return
        }
        startQuestion()
    }

    /// Called from the handoff screen's "I'm ready" button.
    func continueAfterHandoff() {
        startQuestion()
    }

    deinit { ticker?.cancel() }
}
