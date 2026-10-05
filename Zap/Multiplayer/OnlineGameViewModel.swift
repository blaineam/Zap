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
        case drawing(CardGrid)        // press-your-luck after a correct answer
        case waitingForOpponent
        case finished
    }

    private var pending: (question: Question, chosen: Int, correct: Bool, seconds: Double, round: Int)?

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var timeRemaining: Double = Scoring.answerWindowSeconds
    @Published private(set) var selectedIndex: Int?

    let questions: [Question]
    let localSlot: PlayerSlot
    let effects = ZapEffectsController()

    private var gkMatch: GKTurnBasedMatch
    private let gameCenter: GameCenterManager
    private let turnEvents: TurnEventHandler
    private let sound = SoundManager.shared
    private var ticker: AnyCancellable?
    private var questionStart = Date()

    init(match: Match, gkMatch: GKTurnBasedMatch, bank: QuestionBank, gameCenter: GameCenterManager,
         turnEvents: TurnEventHandler, localPlayerId: String) {
        self.match = match
        self.gkMatch = gkMatch
        self.gameCenter = gameCenter
        self.turnEvents = turnEvents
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
    var opponentName: String { match.player(at: localSlot.opponent).shownName }
    var localColor: Color { Color(hex: match.player(at: localSlot).colorHex) }

    /// Game Center's id for this match (both devices share it).
    var matchID: String { gkMatch.matchID }

    /// The opponent took their turn / the match ended on their device. Adopt
    /// Game Center's newer state — unless the local player is mid-turn, when
    /// the local copy holds answers Game Center hasn't seen yet.
    func applyRemoteUpdate(_ remote: Match, gkMatch newer: GKTurnBasedMatch) {
        guard newer.matchID == gkMatch.matchID else { return }
        switch phase {
        case .waitingForOpponent, .finished: break
        case .answering, .revealing, .drawing: return
        }
        gkMatch = newer
        match = remote
        start()
    }

    private func start() {
        if match.isComplete {
            phase = .finished
            // Opened (or refreshed into) a completed match: count it if this
            // device hasn't yet. Idempotent — see TurnEventHandler.
            turnEvents.recordCompletionIfNeeded(handle: gkMatch, match: match)
            return
        }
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
        pending = (q, index, correct, elapsed, localRound)
        // No lightning for a correct answer — it just earns a draw.
        if correct { sound.play(.correct); sound.haptic(success: true) }
        else { sound.play(.wrong); sound.haptic(success: false); effects.wrong() }

        let prelim = AnsweredQuestion(questionID: q.id, roundIndex: localRound, chosenIndex: index,
                                      correct: correct, secondsTaken: elapsed, pointsAwarded: 0)
        phase = .revealing(prelim)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self else { return }
            if correct {
                self.phase = .drawing(CardGrid(seed: self.match.gridSeed(round: self.localRound)))
            } else {
                self.commit(pointsAwarded: 0, drawSeed: nil, slots: [])
            }
        }
    }

    /// Called by `CardDrawView` when the player locks or busts.
    func completeDraw(slots: [Int], busted: Bool, pot: Int) {
        guard case .drawing(let grid) = phase else { return }
        commit(pointsAwarded: pot, drawSeed: grid.seed, slots: slots)
    }

    private func commit(pointsAwarded: Int, drawSeed: UInt64?, slots: [Int]) {
        guard let p = pending else { return }
        pending = nil
        let answer = AnsweredQuestion(questionID: p.question.id, roundIndex: p.round, chosenIndex: p.chosen,
                                      correct: p.correct, secondsTaken: p.seconds, pointsAwarded: pointsAwarded,
                                      drawSeed: drawSeed, drawnSlots: slots)
        match.recordAnswer(answer, by: localSlot)
        if match.answersGiven(by: localSlot) >= match.totalRounds { endLocalTurn() }
        else { startQuestion() }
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
                    // The finishing device records through the same once-per-
                    // match ledger as the listener's matchEnded path, so a
                    // later (or replayed) event can't count it again.
                    turnEvents.recordCompletionIfNeeded(handle: gkMatch, match: match)
                }
            } catch {
                // Surface minimally; the match stays recoverable from GC state.
            }
        }
    }

    var isRevealing: Bool { if case .revealing = phase { return true }; return false }
}
