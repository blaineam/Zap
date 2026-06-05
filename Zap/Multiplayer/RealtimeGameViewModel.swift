import SwiftUI
import GameKit
import Combine
import ZapCore

/// Drives a real-time `GKMatch` Zap duel. Both players see the SAME question
/// (seeded order) on a shared clock and race to answer. The faster correct
/// answer **wins the trivia race** and earns a press-your-luck card draw; the
/// other player watches and scores nothing that round. Points come from the
/// banked pot. Host (smaller game id) picks category + seed.
@MainActor
final class RealtimeGameViewModel: NSObject, ObservableObject {

    enum Phase: Equatable {
        case connecting
        case answering
        case waitingOpponent     // you answered, opponent hasn't
        case drawing(CardGrid)   // you won the race — press your luck
        case watchingDraw        // opponent won the race — they're drawing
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
    /// Last opponent draw result, for the watcher panel.
    @Published private(set) var opponentDrawSummary: String?
    /// Slots the opponent has flipped this round (live), for the spectator view.
    @Published private(set) var liveOpponentDraw: [Int] = []
    @Published private(set) var opponentBusted = false

    let effects = ZapEffectsController()

    private let bank: QuestionBank
    private let gkMatch: GKMatch
    private let localPlayerId: String
    private var opponentName = "Opponent"
    private var opponentId = "opponent"
    private(set) var isHost = false
    private var didHandshake = false
    private var gameBegun = false
    private let chose: Bool                 // did the local player pick the category?
    private var remoteCategory: String?     // opponent's preferred category (from .hello)
    private var remoteChose = false

    private var categoryID: String
    private var seed: UInt64 = 0
    private var totalRounds = 7
    private var questions: [Question] = []

    private var localAnswers: [Int: (correct: Bool, seconds: Double)] = [:]
    private var remoteAnswers: [Int: (correct: Bool, seconds: Double)] = [:]
    private var localPoints: [Int: Int] = [:]
    private var remotePoints: [Int: Int] = [:]
    private var localDraws: [Int: (slots: [Int], busted: Bool)] = [:]
    private var remoteDraws: [Int: (slots: [Int], busted: Bool)] = [:]
    private var decided: Set<Int> = []

    private let sound = SoundManager.shared
    private var ticker: AnyCancellable?
    private var questionStart = Date()

    /// `chose` is true when the local player actively picked `preferredCategory`
    /// (started the match); false when they joined an invite and are deferring to
    /// the inviter's pick.
    init(match: GKMatch, bank: QuestionBank, localPlayerId: String, preferredCategory: String, chose: Bool) {
        self.gkMatch = match
        self.bank = bank
        self.localPlayerId = localPlayerId
        self.categoryID = preferredCategory
        self.chose = chose
        super.init()
        gkMatch.delegate = self
        maybeStart()
    }

    /// Host election + the config handshake MUST wait until both players are
    /// actually connected. Joining from an invite often runs `init` before the
    /// connection finishes, when `match.players` is still empty — electing the
    /// host then makes BOTH sides think they're host, and a config sent that
    /// early is dropped (so the other side is stuck on "Connecting"). Defer
    /// until `expectedPlayerCount == 0`.
    private func maybeStart() {
        guard !didHandshake, gkMatch.expectedPlayerCount == 0 else { return }
        didHandshake = true
        let opp = gkMatch.players.first
        opponentName = opp?.displayName ?? "Opponent"
        opponentId = opp?.gamePlayerID ?? "opponent"
        let allIds = gkMatch.players.map(\.gamePlayerID) + [localPlayerId]
        isHost = (localPlayerId == allIds.min())
        send(.hello(name: GKLocalPlayer.local.displayName, category: categoryID, chose: chose))
        // The host finalizes category + seed once it has the opponent's hello.
        if isHost { tryStartHost() }
        // Guest stays on .connecting until it receives .config.
    }

    /// Host-only: once we know the opponent's category preference, agree on the
    /// category (the chooser wins — so an inviter's pick beats a joiner's
    /// default), pick the seed, broadcast config, and begin.
    private func tryStartHost() {
        guard isHost, didHandshake, !gameBegun, remoteCategory != nil else { return }
        categoryID = agreedCategory()
        seed = UInt64.random(in: .min ... .max)
        sendConfig()
        beginGame()
    }

    private func agreedCategory() -> String {
        let remoteCat = remoteCategory ?? categoryID
        if chose && !remoteChose { return categoryID }   // I picked, they didn't
        if !chose && remoteChose { return remoteCat }    // they picked, I didn't
        return categoryID                                // both/neither → host's
    }

    private func sendConfig() {
        send(.config(categoryID: categoryID, seed: seed, totalRounds: totalRounds))
    }

    // MARK: - Derived UI

    var localSlot: PlayerSlot { isHost ? .one : .two }
    var currentQuestion: Question? { currentRound < questions.count ? questions[currentRound] : nil }
    var opponentDisplayName: String { opponentName }
    var localColor: Color { isHost ? ZapTheme.voltYellow : ZapTheme.voltBlue }
    var accentColor: Color { localColor }
    var opponentColor: Color { isHost ? ZapTheme.voltBlue : ZapTheme.voltYellow }
    var isRevealing: Bool { phase == .revealing }
    var roundLabel: String { "\(min(currentRound + 1, totalRounds)) / \(totalRounds)" }
    /// The shared grid for the round currently being watched.
    var watchGrid: CardGrid { CardGrid(seed: Match.gridSeed(rangeSeed: seed, round: currentRound)) }

    /// Broadcast a card flip so the watching opponent sees it live.
    func broadcastFlip(_ slot: Int) { send(.flip(round: currentRound, slot: slot)) }

    // MARK: - Game flow

    private func beginGame() {
        guard !gameBegun else { return }   // config may arrive more than once
        gameBegun = true
        questions = bank.matchQuestions(categoryID: categoryID, seed: seed, count: totalRounds)
        startRound(0)
    }

    private func startRound(_ r: Int) {
        currentRound = r
        guard r < totalRounds, currentQuestion != nil else { finish(); return }
        selectedIndex = nil
        opponentAnsweredThisRound = (remoteAnswers[r] != nil)
        opponentDrawSummary = nil
        liveOpponentDraw = []
        opponentBusted = false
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
        localAnswers[currentRound] = (correct, elapsed)

        // No lightning for a correct answer — winning the race just earns a draw.
        if correct { sound.play(.correct); sound.haptic(success: true) }
        else { sound.play(.wrong); sound.haptic(success: false); effects.wrong() }

        send(.answer(round: currentRound, correct: correct, points: 0, seconds: elapsed))

        // The HOST decides the race as it observes answers; the GUEST waits for
        // the host's verdict. First correct answer wins and locks out the other.
        if isHost { hostObserve(round: currentRound, slot: localSlot, correct: correct) }
        if phase == .answering { phase = .waitingOpponent }
    }

    /// Host-only: react to an observed answer. The FIRST correct answer the host
    /// sees (its own or the relayed guest answer) wins the draw — decided
    /// instantly, no waiting on un-synced reaction clocks.
    private func hostObserve(round r: Int, slot: PlayerSlot, correct: Bool) {
        guard isHost, !decided.contains(r) else { return }
        if correct {
            decided.insert(r)
            send(.winner(round: r, winner: slot))
            applyDecision(round: r, winner: slot)
        } else if localAnswers[r] != nil && remoteAnswers[r] != nil {
            // Both answered, neither was correct → nobody draws.
            decided.insert(r)
            send(.noDraw(round: r))
            applyNoDraw(round: r)
        }
    }

    /// Route this device by the decided winner: draw if it's you, else watch
    /// (and lock out — stop answering immediately).
    private func applyDecision(round r: Int, winner: PlayerSlot) {
        stopTicker()
        if winner == localSlot {
            phase = .drawing(CardGrid(seed: Match.gridSeed(rangeSeed: seed, round: r)))
        } else {
            phase = .watchingDraw
        }
    }

    private func applyNoDraw(round r: Int) {
        stopTicker()
        localPoints[r] = 0; remotePoints[r] = 0
        goReveal()
    }

    /// Called by `CardDrawView` when the local race winner locks or busts.
    func completeDraw(slots: [Int], busted: Bool, pot: Int) {
        guard case .drawing = phase else { return }
        let r = currentRound
        localPoints[r] = pot
        localDraws[r] = (slots, busted)
        localScore = localPoints.values.reduce(0, +)
        send(.draw(round: r, slots: slots, busted: busted, pot: pot))
        goReveal()
    }

    private func goReveal() {
        phase = .revealing
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { [weak self] in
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
        Task {
            guard GKLocalPlayer.local.isAuthenticated, won else { return }
            try? await GKLeaderboard.submitScore(1, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [GameCenterManager.winsLeaderboardID])
        }
    }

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
            appendAnswer(&match, slot: .one, round: r, local: isHost)
            appendAnswer(&match, slot: .two, round: r, local: !isHost)
        }
        let s1 = match.score(for: .one), s2 = match.score(for: .two)
        match.outcome = s1 > s2 ? .player1Won : (s2 > s1 ? .player2Won : .tied)
        return match
    }

    private func appendAnswer(_ match: inout Match, slot: PlayerSlot, round r: Int, local: Bool) {
        let ans = local ? localAnswers[r] : remoteAnswers[r]
        guard let ans else { return }
        let pts = (local ? localPoints[r] : remotePoints[r]) ?? 0
        let draw = local ? localDraws[r] : remoteDraws[r]
        match.answersByPlayer[slot]?.append(
            AnsweredQuestion(questionID: questions[safe: r]?.id ?? UUID(), roundIndex: r,
                             chosenIndex: ans.correct ? 0 : 1, correct: ans.correct, secondsTaken: ans.seconds,
                             pointsAwarded: pts,
                             drawSeed: draw != nil ? Match.gridSeed(rangeSeed: seed, round: r) : nil,
                             drawnSlots: draw?.slots ?? []))
    }

    func leave() { gkMatch.disconnect() }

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
        case .answer(let round, let correct, _, let seconds):
            remoteAnswers[round] = (correct, seconds)
            if round == currentRound { opponentAnsweredThisRound = true }
            // Host arbitrates the moment it sees the opponent's answer.
            if isHost { hostObserve(round: round, slot: localSlot.opponent, correct: correct) }
        case .winner(let round, let winner):
            guard !isHost, !decided.contains(round) else { break }
            decided.insert(round)
            applyDecision(round: round, winner: winner)
        case .noDraw(let round):
            guard !isHost, !decided.contains(round) else { break }
            decided.insert(round)
            applyNoDraw(round: round)
        case .flip(let round, let slot):
            // Live: reveal the opponent's pick as they make it.
            if round == currentRound, !liveOpponentDraw.contains(slot) {
                liveOpponentDraw.append(slot)
            }
        case .draw(let round, let slots, let busted, let pot):
            remotePoints[round] = pot
            remoteDraws[round] = (slots, busted)
            opponentScore = remotePoints.values.reduce(0, +)
            opponentBusted = busted
            if round == currentRound { liveOpponentDraw = slots } // reconcile to the authoritative list
            opponentDrawSummary = busted ? "\(opponentName) got ZAPPED!" : "\(opponentName) banked \(pot)"
            // Hold a beat so the final card (and any bust) lands before reveal.
            if phase == .watchingDraw, round == currentRound {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    guard let self, self.phase == .watchingDraw else { return }
                    self.goReveal()
                }
            }
        case .hello(_, let category, let choseFlag):
            // Record the opponent's category preference; the host now has what it
            // needs to agree on the category and start (or re-send config if its
            // first one raced ahead of the connection).
            remoteCategory = category
            remoteChose = choseFlag
            if isHost, didHandshake {
                if gameBegun { sendConfig() } else { tryStartHost() }
            }
        case .rematch:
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
        Task { @MainActor in
            switch state {
            case .connected:
                // Now that everyone's connected, run the deferred handshake.
                self.maybeStart()
            case .disconnected:
                guard self.phase != .finished else { return }
                self.stopTicker()
                self.phase = .opponentLeft
            default:
                break
            }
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
