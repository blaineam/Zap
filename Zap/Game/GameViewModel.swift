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
        case drawing(CardGrid)          // press-your-luck card phase after a correct answer
        case handoff(nextName: String)
        case finished
    }

    /// The answer context held while the reveal + draw phase play out (points
    /// aren't final until the card draw locks or busts).
    private struct DrawContext {
        let question: Question
        let chosen: Int
        let correct: Bool
        let seconds: Double
        let round: Int
    }
    private var drawContext: DrawContext?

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
    private let totalQuestionsAvailable: Int

    private var ticker: AnyCancellable?
    private var questionStart = Date()

    /// Runs `work` after `delay` seconds. Production: `DispatchQueue.main.asyncAfter`.
    typealias RevealScheduler = @MainActor (_ delay: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> Void
    static let mainQueueScheduler: RevealScheduler = { delay, work in
        var delay = delay
        #if DEBUG
        // UI tests stretch the reveal to assert it, or shorten it to play fast.
        if let seconds = UITestMode.revealSeconds { delay = seconds }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    private let scheduleReveal: RevealScheduler
    private let history: QuestionHistory
    private let achievements: AchievementsManager

    /// `history`, `achievements` and `scheduleReveal` are test seams; production
    /// passes nothing and gets the shared singletons + the main-queue delay.
    init(config: GameConfig, bank: QuestionBank,
         history: QuestionHistory? = nil,
         achievements: AchievementsManager? = nil,
         scheduleReveal: RevealScheduler? = nil) {
        self.config = config
        let history = history ?? QuestionHistory.shared
        self.history = history
        self.achievements = achievements ?? AchievementsManager.shared
        self.scheduleReveal = scheduleReveal ?? Self.mainQueueScheduler
        // Pass the per-category seen-ID set for local play so fresh questions
        // are picked first. Multiplayer matches derive order from the shared
        // seed only (no excluding) so both devices always agree.
        let seenIDs: Set<UUID> = config.isLocalPlay
            ? history.seenIDs(for: config.categoryID)
            : []
        let totalAvailable = bank.questions(in: config.categoryID).count
        self.totalQuestionsAvailable = totalAvailable
        let p1 = Player.localGuest
        let p2 = config.mode == .passAndPlay ? Player.localChallenger : Player.localGuest
        self.match = Match(
            categoryID: config.categoryID,
            totalRounds: config.totalRounds,
            player1: p1,
            player2: p2,
            rangeSeed: config.seed
        )
        self.questions = bank.matchQuestions(
            categoryID: config.categoryID,
            seed: config.seed,
            count: config.totalRounds,
            excluding: seenIDs
        )
        startQuestion()
    }

    // MARK: - Derived UI state

    /// Index of the active player's current question = how many they've answered.
    private var activeIndex: Int { match.answersGiven(by: activeSlot) }
    var currentQuestion: Question? { activeIndex < questions.count ? questions[activeIndex] : nil }
    var responderSlot: PlayerSlot { activeSlot }
    var responderName: String { match.player(at: activeSlot).shownName }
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

        // No lightning for a correct answer — getting it right just earns you a
        // draw. The drama (and the lightning) is saved for drawing a Zap.
        if correct {
            sound.play(.correct); sound.haptic(success: true)
        } else {
            sound.play(.wrong); sound.haptic(success: false)
            effects.wrong()
        }

        // Reveal the answer just given (points aren't final until the draw).
        let prelim = AnsweredQuestion(questionID: q.id, roundIndex: activeIndex, chosenIndex: index,
                                      correct: correct, secondsTaken: elapsed, pointsAwarded: 0)
        drawContext = DrawContext(question: q, chosen: index, correct: correct, seconds: elapsed, round: activeIndex)
        phase = .revealing(prelim)
        scheduleReveal(1.4) { [weak self] in
            guard let self else { return }
            if correct {
                // Earn a press-your-luck draw on the shared, deterministic grid.
                self.phase = .drawing(CardGrid(seed: self.match.gridSeed(round: self.activeIndex)))
            } else {
                self.recordAndAdvance(pointsAwarded: 0, drawSeed: nil, slots: [])
            }
        }
    }

    /// Called by `CardDrawView` when the player locks or busts.
    func completeDraw(slots: [Int], busted: Bool, pot: Int) {
        guard case .drawing(let grid) = phase else { return }
        recordAndAdvance(pointsAwarded: pot, drawSeed: grid.seed, slots: slots)
    }

    private func recordAndAdvance(pointsAwarded: Int, drawSeed: UInt64?, slots: [Int]) {
        guard let ctx = drawContext else { return }
        let answer = AnsweredQuestion(questionID: ctx.question.id, roundIndex: ctx.round, chosenIndex: ctx.chosen,
                                      correct: ctx.correct, secondsTaken: ctx.seconds, pointsAwarded: pointsAwarded,
                                      drawSeed: drawSeed, drawnSlots: slots)
        drawContext = nil
        match.recordAnswer(answer, by: activeSlot)
        advanceAfterReveal()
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
            phase = .handoff(nextName: match.player(at: .two).shownName)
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
        // Persist seen question IDs so future local games deprioritize repeats.
        if config.isLocalPlay {
            history.recordSeen(
                questions.map(\.id),
                categoryID: config.categoryID,
                totalAvailable: totalQuestionsAvailable
            )
        }
        // Record stats + Game Center achievements for the device owner (slot one).
        achievements.recordCompletedMatch(
            localSlot: .one, match: match, isVersus: config.mode == .passAndPlay)
    }

    /// Called from the handoff screen's "I'm ready" button.
    func continueAfterHandoff() { startQuestion() }

    deinit { ticker?.cancel() }
}
