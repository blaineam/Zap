import SwiftUI
import GameKit
import Combine
import ZapCore

/// Drives a real-time `GKMatch` trivia duel. Both players see the SAME question
/// (seeded order) against a shared answer clock, exchange one `.answer` per
/// round over the match data channel, reveal once both have answered (or timed
/// out), and advance in lockstep. Host (smaller game id) picks category + seed.
@MainActor
final class RealtimeGameViewModel: NSObject, ObservableObject {

    enum Phase: Equatable {
        case connecting
        case answering
        case waitingOpponent     // you answered, opponent hasn't
        case revealing
        case finished
        case opponentLeft
    }

    @Published private(set) var phase: Phase = .connecting
    @Published private(set) var timeRemaining = Scoring.answerWindowSeconds
    @Published private(set) var selectedIndex: Int?
    @Published private(set) var localScore = 0
    @Published private(set) var opponentScore = 0
    @Published private(set) var currentRound = 0
    @Published private(set) var opponentAnsweredThisRound = false

    let effects = ZapEffectsController()

    private let bank: QuestionBank
    private let gkMatch: GKMatch
    private let localPlayerId: String
    private let opponentName: String
    private let opponentId: String
    let isHost: Bool

    private var categoryID: String
    private var seed: UInt64 = 0
    private var totalRounds = 7
    private var questions: [Question] = []

    private var localResults: [Int: (correct: Bool, points: Int)] = [:]
    private var remoteResults: [Int: (correct: Bool, points: Int)] = [:]

    private let sound = SoundManager.shared
    private var ticker: AnyCancellable?
    private var questionStart = Date()

    /// `preferredCategory` is the local player's pick; the host's pick wins and
    /// is broadcast to the guest in `.config`.
    init(match: GKMatch, bank: QuestionBank, localPlayerId: String, preferredCategory: String) {
        self.gkMatch = match
        self.bank = bank
        self.localPlayerId = localPlayerId
        self.categoryID = preferredCategory
        let opp = match.players.first
        self.opponentName = opp?.displayName ?? "Opponent"
        self.opponentId = opp?.gamePlayerID ?? "opponent"
        let allIds = match.players.map(\.gamePlayerID) + [localPlayerId]
        self.isHost = (localPlayerId == allIds.min())
        super.init()
        gkMatch.delegate = self
        send(.hello(name: GKLocalPlayer.local.displayName))
        if isHost {
            seed = UInt64.random(in: .min ... .max)
            send(.config(categoryID: categoryID, seed: seed, totalRounds: totalRounds))
            beginGame()
        }
        // Guest waits for .config.
    }

    // MARK: - Derived UI

    var localSlot: PlayerSlot { isHost ? .one : .two }
    var currentQuestion: Question? { currentRound < questions.count ? questions[currentRound] : nil }
    var opponentDisplayName: String { opponentName }
    var localColor: Color { isHost ? ZapTheme.voltYellow : ZapTheme.voltBlue }
    var isRevealing: Bool { phase == .revealing }
    var roundLabel: String { "\(min(currentRound + 1, totalRounds)) / \(totalRounds)" }

    // MARK: - Game flow

    private func beginGame() {
        questions = bank.matchQuestions(categoryID: categoryID, seed: seed, count: totalRounds)
        startRound(0)
    }

    private func startRound(_ r: Int) {
        currentRound = r
        guard r < totalRounds, currentQuestion != nil else { finish(); return }
        selectedIndex = nil
        opponentAnsweredThisRound = (remoteResults[r] != nil)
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
        guard phase == .answering else { return }
        timeRemaining = max(0, Scoring.answerWindowSeconds - Date().timeIntervalSince(questionStart))
        if timeRemaining <= 0 { answer(index: -1) }
    }

    func answer(index: Int) {
        guard phase == .answering, let q = currentQuestion else { return }
        stopTicker()
        selectedIndex = index >= 0 ? index : nil
        let elapsed = Date().timeIntervalSince(questionStart)
        let correct = index == q.correctIndex
        let points = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: elapsed)
        localResults[currentRound] = (correct, points)
        localScore = localResults.values.reduce(0) { $0 + $1.points }

        if correct { sound.play(.correct); sound.haptic(success: true); effects.correct(color: localColor) }
        else { sound.play(.wrong); sound.haptic(success: false); effects.wrong() }

        send(.answer(round: currentRound, correct: correct, points: points, seconds: elapsed))

        if remoteResults[currentRound] != nil {
            goReveal()
        } else {
            phase = .waitingOpponent
        }
    }

    private func goReveal() {
        phase = .revealing
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            let next = self.currentRound + 1
            if next >= self.totalRounds { self.finish() } else { self.startRound(next) }
        }
    }

    private func finish() {
        stopTicker()
        phase = .finished
        sound.play(.zap)
        let match = buildResultMatch()
        resultMatch = match
        AchievementsManager.shared.recordCompletedMatch(localSlot: localSlot, match: match, isVersus: true)
        let won = (match.outcome == .player1Won && localSlot == .one)
               || (match.outcome == .player2Won && localSlot == .two)
        let score = localScore
        Task {
            guard GKLocalPlayer.local.isAuthenticated else { return }
            try? await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [GameCenterManager.bestScoreLeaderboardID])
            if won {
                try? await GKLeaderboard.submitScore(1, context: 0, player: GKLocalPlayer.local,
                                                     leaderboardIDs: [GameCenterManager.winsLeaderboardID])
            }
        }
    }

    /// Final match snapshot for the results screen (and achievements).
    @Published private(set) var resultMatch: Match?

    private func buildResultMatch() -> Match {
        let hostPlayer = Player(id: isHost ? localPlayerId : opponentId,
                                displayName: isHost ? GKLocalPlayer.local.displayName : opponentName,
                                colorHex: "FFD400")
        let guestPlayer = Player(id: isHost ? opponentId : localPlayerId,
                                 displayName: isHost ? opponentName : GKLocalPlayer.local.displayName,
                                 colorHex: "1FB6FF")
        var match = Match(categoryID: categoryID, totalRounds: totalRounds,
                          player1: hostPlayer, player2: guestPlayer, rangeSeed: seed)
        for r in 0..<totalRounds {
            let host = isHost ? localResults[r] : remoteResults[r]
            let guest = isHost ? remoteResults[r] : localResults[r]
            if let host {
                match.answersByPlayer[.one]?.append(.init(questionID: questions[safe: r]?.id ?? UUID(),
                    roundIndex: r, chosenIndex: host.correct ? 0 : 1, correct: host.correct, secondsTaken: 0, pointsAwarded: host.points))
            }
            if let guest {
                match.answersByPlayer[.two]?.append(.init(questionID: questions[safe: r]?.id ?? UUID(),
                    roundIndex: r, chosenIndex: guest.correct ? 0 : 1, correct: guest.correct, secondsTaken: 0, pointsAwarded: guest.points))
            }
        }
        let s1 = match.score(for: .one), s2 = match.score(for: .two)
        match.outcome = s1 > s2 ? .player1Won : (s2 > s1 ? .player2Won : .tied)
        return match
    }

    func leave() {
        gkMatch.disconnect()
    }

    // MARK: - Networking

    private func send(_ message: RealtimeMessage) {
        try? gkMatch.sendData(toAllPlayers: message.encoded(), with: .reliable)
    }

    private func handle(_ message: RealtimeMessage) {
        switch message {
        case .config(let cat, let s, let rounds):
            guard !isHost else { return }
            categoryID = cat; seed = s; totalRounds = rounds
            beginGame()
        case .answer(let round, let correct, let points, _):
            remoteResults[round] = (correct, points)
            opponentScore = remoteResults.values.reduce(0) { $0 + $1.points }
            if round == currentRound { opponentAnsweredThisRound = true }
            // If we've already answered this round and were waiting, reveal now.
            if round == currentRound, localResults[round] != nil, phase == .waitingOpponent {
                goReveal()
            }
        case .rematch:
            break // future: surface a rematch prompt
        case .hello:
            break
        }
    }
}

extension RealtimeGameViewModel: GKMatchDelegate {
    nonisolated func match(_ match: GKMatch, didReceive data: Data, fromRemotePlayer player: GKPlayer) {
        guard let msg = RealtimeMessage.decode(data) else { return }
        Task { @MainActor in self.handle(msg) }
    }

    nonisolated func match(_ match: GKMatch, player: GKPlayer, didChange state: GKPlayerConnectionState) {
        guard state == .disconnected else { return }
        Task { @MainActor in
            guard self.phase != .finished else { return }
            self.stopTicker()
            self.phase = .opponentLeft
        }
    }

    nonisolated func match(_ match: GKMatch, didFailWithError error: Error?) {
        Task { @MainActor in
            guard self.phase != .finished else { return }
            self.phase = .opponentLeft
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
