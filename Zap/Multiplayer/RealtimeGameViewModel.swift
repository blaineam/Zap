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
    /// Rematch handshake (reuses the live connection — no re-matchmaking).
    @Published private(set) var localWantsRematch = false
    @Published private(set) var opponentWantsRematch = false
    @Published private(set) var opponentDidLeave = false   // disconnected (rematch impossible)
    /// Relay duels only: our own connection dropped and is being retried.
    @Published private(set) var connectionLost = false
    /// True for a link-up with a friend over the relay (Android / web / other).
    var isRelay: Bool { link != nil }

    let effects = ZapEffectsController()

    private let bank: QuestionBank
    private let gkMatch: GKMatch?
    /// Set for a cross-play duel over a Tether relay lobby (instead of `gkMatch`).
    private let link: RealtimeLink?
    private let localPlayerId: String
    private var storedOpponentName = "Opponent"
    private var opponentName: String {
        // Peer-authored (relay lobby name / Game Center alias): bound its length.
        if let link, !link.opponentName.isEmpty { return String(link.opponentName.prefix(MatchLimits.maxDisplayNameLength)) }
        return String(storedOpponentName.prefix(MatchLimits.maxDisplayNameLength))
    }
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
    /// If the opponent already answered correctly this round, the reaction time
    /// you must beat. Once your own clock passes it you've lost the race, so your
    /// turn ends immediately rather than waiting out the full answer window.
    private var raceDeadline: Double?

    private let sound = SoundManager.shared
    private var ticker: AnyCancellable?
    private var questionStart = Date()

    /// `chose` is true when the local player actively picked `preferredCategory`
    /// (started the match); false when they joined an invite and are deferring to
    /// the inviter's pick.
    init(match: GKMatch, bank: QuestionBank, localPlayerId: String, preferredCategory: String, chose: Bool) {
        self.gkMatch = match
        self.link = nil
        self.bank = bank
        self.localPlayerId = localPlayerId
        self.categoryID = preferredCategory
        self.chose = chose
        super.init()
        match.delegate = self
        maybeStart()
    }

    /// Cross-play duel over a relay lobby. The lobby host is the duel host: it
    /// picks the category + seed and sends `.config` immediately (the guest
    /// has no category say), so there is no hello handshake to wait for.
    init(link: RealtimeLink, bank: QuestionBank, localPlayerId: String, category: String) {
        self.gkMatch = nil
        self.link = link
        self.bank = bank
        self.localPlayerId = localPlayerId
        self.categoryID = category
        self.chose = true
        super.init()
        link.onMessage = { [weak self] in self?.handle($0) }
        link.onEvent = { [weak self] in self?.handleLink($0) }
        didHandshake = true
        isHost = link.isHost
        link.begin()
        if isHost {
            seed = UInt64.random(in: .min ... .max)
            sendConfig()
            beginGame()
        }
        // Guest stays on .connecting until the host's .config arrives.
    }

    /// Host election + the config handshake MUST wait until both players are
    /// actually connected. Joining from an invite often runs `init` before the
    /// connection finishes, when `match.players` is still empty — electing the
    /// host then makes BOTH sides think they're host, and a config sent that
    /// early is dropped (so the other side is stuck on "Connecting"). Defer
    /// until `expectedPlayerCount == 0`.
    private func maybeStart() {
        guard let gkMatch, !didHandshake, gkMatch.expectedPlayerCount == 0 else { return }
        didHandshake = true
        let opp = gkMatch.players.first
        storedOpponentName = opp?.displayName ?? "Opponent"
        opponentId = opp?.gamePlayerID ?? "opponent"
        isHost = Self.isHost(localId: localPlayerId, otherIds: gkMatch.players.map(\.gamePlayerID))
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
        Self.agreedCategory(local: categoryID, localChose: chose, remote: remoteCategory, remoteChose: remoteChose)
    }

    // MARK: - Pure decisions (both devices must reach the same verdict)

    /// Host election: the player with the lexically-smallest game id hosts.
    static func isHost(localId: String, otherIds: [String]) -> Bool {
        let allIds = otherIds + [localId]
        return localId == allIds.min()
    }

    /// Category agreement, evaluated on the host: the chooser's pick wins.
    static func agreedCategory(local: String, localChose: Bool, remote: String?, remoteChose: Bool) -> String {
        let remoteCat = remote ?? local
        if localChose && !remoteChose { return local }   // I picked, they didn't
        if !localChose && remoteChose { return remoteCat } // they picked, I didn't
        return local                                     // both/neither → host's
    }

    typealias RoundAnswer = (correct: Bool, seconds: Double)
    typealias RoundDraw = (slots: [Int], busted: Bool)

    enum RaceVerdict: Equatable { case localDraws, remoteDraws, nobody }

    /// Who wins round's trivia race. The faster CORRECT reaction wins the draw;
    /// exact ties break to the host; both wrong → nobody draws.
    static func raceVerdict(local la: RoundAnswer, remote ra: RoundAnswer, isHost: Bool) -> RaceVerdict {
        if la.correct && !ra.correct { return .localDraws }
        if !la.correct && ra.correct { return .remoteDraws }
        if la.correct && ra.correct {
            // Faster reaction wins. Exact ties are effectively impossible with
            // continuous reaction times; break deterministically by host.
            let localWins = la.seconds != ra.seconds ? la.seconds < ra.seconds : isHost
            return localWins ? .localDraws : .remoteDraws
        }
        return .nobody
    }

    private func sendConfig() {
        send(.config(categoryID: categoryID, seed: seed, totalRounds: totalRounds))
    }

    // MARK: - Derived UI

    var localSlot: PlayerSlot { isHost ? .one : .two }
    var currentQuestion: Question? { currentRound < questions.count ? questions[currentRound] : nil }
    var opponentDisplayName: String { Player.shownName(opponentName) }
    var localColor: Color { isHost ? ZapTheme.voltYellow : ZapTheme.voltBlue }
    var accentColor: Color { localColor }
    var opponentColor: Color { isHost ? ZapTheme.voltBlue : ZapTheme.voltYellow }
    var isRevealing: Bool { phase == .revealing }
    var roundLabel: String { "\(min(currentRound + 1, totalRounds)) / \(totalRounds)" }
    /// Whether the local player's answer this round was correct (for the
    /// "waiting" message — "you got it, waiting to see who was faster").
    var localAnsweredCorrectly: Bool { localAnswers[currentRound]?.correct ?? false }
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
        raceDeadline = nil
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
        let elapsed = Date().timeIntervalSince(questionStart)
        timeRemaining = max(0, Scoring.answerWindowSeconds - elapsed)
        // You've run past the opponent's winning reaction time — you can no
        // longer win the race, so your turn ends now (you don't get to draw).
        if let deadline = raceDeadline, elapsed >= deadline { loseRace(); return }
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

        // Decide once both have answered — comparing REACTION TIME, which each
        // player measures locally, so it's fair regardless of who's host or who
        // has more network latency.
        if remoteAnswers[currentRound] != nil { adjudicate(currentRound) }
        else { phase = .waitingOpponent }
    }

    /// You ran out of race time — the opponent answered correctly faster than
    /// you can now. End your turn (count it as not winning the race) and let the
    /// shared adjudication hand the draw to the opponent.
    private func loseRace() {
        guard phase == .answering, !decided.contains(currentRound) else { return }
        stopTicker()
        let elapsed = Date().timeIntervalSince(questionStart)
        localAnswers[currentRound] = (correct: false, seconds: elapsed)
        send(.answer(round: currentRound, correct: false, points: 0, seconds: elapsed))
        adjudicate(currentRound)
    }

    /// Both players have answered round `r`. The faster CORRECT reaction wins the
    /// draw; the other watches. Both devices run this with the identical pair of
    /// answers, so they reach the same verdict with no central arbiter (and no
    /// host advantage).
    private func adjudicate(_ r: Int) {
        guard !decided.contains(r), let la = localAnswers[r], let ra = remoteAnswers[r] else { return }
        decided.insert(r)
        stopTicker()
        let localWins: Bool
        switch Self.raceVerdict(local: la, remote: ra, isHost: isHost) {
        case .localDraws: localWins = true
        case .remoteDraws: localWins = false
        case .nobody:
            localPoints[r] = 0; remotePoints[r] = 0   // both missed it → no draw
            goReveal(); return
        }
        if localWins {
            phase = .drawing(CardGrid(seed: Match.gridSeed(rangeSeed: seed, round: r)))
        } else {
            phase = .watchingDraw
        }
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
        // Cross-play duels with a friend on another platform stay out of Game Center.
        guard link == nil else { return }
        Task {
            guard GKLocalPlayer.local.isAuthenticated, won else { return }
            try? await GKLeaderboard.submitScore(1, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [GameCenterManager.winsLeaderboardID])
        }
    }

    // MARK: - Rematch (reuse the live connection — instant, no matchmaking)

    /// Offer / accept a rematch with the same opponent. When both sides want it,
    /// the game restarts immediately on the existing GKMatch.
    func requestRematch() {
        guard phase == .finished, !localWantsRematch else { return }
        localWantsRematch = true
        send(.rematch)
        if opponentWantsRematch { startRematch() }
    }

    /// Decline / leave — disconnect and let the UI return to the lobby.
    func leaveAfterMatch() { leave() }

    private func startRematch() {
        // Fresh match state on the same connection.
        localAnswers.removeAll(); remoteAnswers.removeAll()
        localPoints.removeAll(); remotePoints.removeAll()
        localDraws.removeAll(); remoteDraws.removeAll()
        decided.removeAll()
        resultMatch = nil
        gameBegun = false
        localScore = 0; opponentScore = 0; currentRound = 0
        localWantsRematch = false; opponentWantsRematch = false
        // Same host + category as before; host re-seeds and broadcasts config.
        if isHost {
            seed = UInt64.random(in: .min ... .max)
            sendConfig()
            beginGame()
        } else {
            phase = .connecting   // wait for the host's new .config
        }
    }

    @Published private(set) var resultMatch: Match?

    private func buildResultMatch() -> Match {
        Self.buildResultMatch(
            isHost: isHost, localPlayerId: localPlayerId,
            localName: link?.localName ?? GKLocalPlayer.local.displayName,
            opponentId: link?.opponentID ?? opponentId, opponentName: opponentName,
            categoryID: categoryID, totalRounds: totalRounds, seed: seed, questions: questions,
            localAnswers: localAnswers, remoteAnswers: remoteAnswers,
            localPoints: localPoints, remotePoints: remotePoints,
            localDraws: localDraws, remoteDraws: remoteDraws)
    }

    /// The finished realtime duel as a `Match` (host = player1), for stats,
    /// achievements and the results screen.
    static func buildResultMatch(isHost: Bool, localPlayerId: String, localName: String,
                                 opponentId: String, opponentName: String,
                                 categoryID: String, totalRounds: Int, seed: UInt64, questions: [Question],
                                 localAnswers: [Int: RoundAnswer], remoteAnswers: [Int: RoundAnswer],
                                 localPoints: [Int: Int], remotePoints: [Int: Int],
                                 localDraws: [Int: RoundDraw], remoteDraws: [Int: RoundDraw]) -> Match {
        let hostPlayer = Player(id: isHost ? localPlayerId : opponentId,
                                displayName: isHost ? localName : opponentName,
                                colorHex: "FFD400")
        let guestPlayer = Player(id: isHost ? opponentId : localPlayerId,
                                 displayName: isHost ? opponentName : localName,
                                 colorHex: "1FB6FF")
        var match = Match(categoryID: categoryID, totalRounds: totalRounds,
                          player1: hostPlayer, player2: guestPlayer, rangeSeed: seed)
        func appendAnswer(slot: PlayerSlot, round r: Int, local: Bool) {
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
        for r in 0..<totalRounds {
            appendAnswer(slot: .one, round: r, local: isHost)
            appendAnswer(slot: .two, round: r, local: !isHost)
        }
        let s1 = match.score(for: .one), s2 = match.score(for: .two)
        match.outcome = s1 > s2 ? .player1Won : (s2 > s1 ? .player2Won : .tied)
        return match
    }

    func leave() {
        gkMatch?.disconnect()
        link?.disconnect()
        stopTicker()
    }

    /// Relay link events: our own connection state and the opponent leaving.
    func handleLink(_ event: RealtimeLinkEvent) {
        switch event {
        case .connectionLost:
            connectionLost = true
        case .connectionRestored:
            connectionLost = false
            resync()
        case .opponentLeft:
            connectionLost = false
            opponentDidLeave = true
            guard phase != .finished else { return }
            stopTicker()
            phase = .opponentLeft
        }
    }

    /// After a reconnect, anything we sent while offline was lost: re-send what
    /// the opponent needs for the current round. Every receiver is idempotent.
    private func resync() {
        guard gameBegun else { return }
        // A guest that missed the config can start; once rounds are underway a
        // repeat would restart a web guest's game, so only re-send before any answer.
        if isHost, localAnswers.isEmpty, remoteAnswers.isEmpty, currentRound == 0 { sendConfig() }
        let r = currentRound
        if let a = localAnswers[r] { send(.answer(round: r, correct: a.correct, points: 0, seconds: a.seconds)) }
        if let d = localDraws[r] { send(.draw(round: r, slots: d.slots, busted: d.busted, pot: localPoints[r] ?? 0)) }
        if phase == .finished && localWantsRematch { send(.rematch) }
    }

    // MARK: - Networking

    private func send(_ message: RealtimeMessage) {
        if let link { link.send(message); return }
        try? gkMatch?.sendData(toAllPlayers: message.encoded(), with: .reliable)
    }

    /// The peer is untrusted: its frames are range-checked before they touch
    /// any state, array subscript, sum or allocation. Out-of-range frames are dropped.
    private func isPlausibleRound(_ round: Int) -> Bool { round >= 0 && round < totalRounds }

    private func handle(_ message: RealtimeMessage) {
        switch message {
        case .config(let cat, let s, let rounds):
            // A repeated config (the host re-sends it if our hello raced the
            // first) must not overwrite a game already under way.
            guard !isHost, !gameBegun else { return }
            // `rounds` sizes the question list and loops; a hostile host could
            // send negative or enormous values.
            guard (1...MatchLimits.maxRounds).contains(rounds), cat.utf8.count <= MatchLimits.maxStringLength else { return }
            categoryID = cat; seed = s; totalRounds = rounds
            beginGame()
        case .answer(let round, let correct, _, let rawSeconds):
            guard isPlausibleRound(round) else { return }
            let seconds = rawSeconds.isFinite ? max(0, min(Scoring.answerWindowSeconds, rawSeconds)) : Scoring.answerWindowSeconds
            remoteAnswers[round] = (correct, seconds)
            if round == currentRound { opponentAnsweredThisRound = true }
            if localAnswers[round] != nil {
                // We both answered → decide now.
                adjudicate(round)
            } else if round == currentRound, correct, phase == .answering {
                // Opponent got it right first. You can still win only by
                // answering correctly FASTER than their reaction time; the
                // moment your clock passes it, you've lost.
                raceDeadline = seconds
                if Date().timeIntervalSince(questionStart) >= seconds { loseRace() }
            }
        case .flip(let round, let slot):
            // Live: reveal the opponent's pick as they make it.
            guard (0..<CardGrid.size).contains(slot) else { return }
            if round == currentRound, !liveOpponentDraw.contains(slot) {
                liveOpponentDraw.append(slot)
            }
        case .draw(let round, let rawSlots, let busted, let rawPot):
            guard isPlausibleRound(round) else { return }
            // Valid, distinct slots only; pot bounded so the running sum cannot overflow.
            var seen = Set<Int>()
            let slots = rawSlots.filter { (0..<CardGrid.size).contains($0) && seen.insert($0).inserted }
            let pot = max(0, min(MatchLimits.maxPot, rawPot))
            remotePoints[round] = pot
            remoteDraws[round] = (slots, busted)
            opponentScore = remotePoints.values.reduce(0, +)
            opponentBusted = busted
            if round == currentRound { liveOpponentDraw = slots } // reconcile to the authoritative list
            opponentDrawSummary = busted ? String(localized: "\(opponentDisplayName) got ZAPPED!") : String(localized: "\(opponentDisplayName) banked \(pot)")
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
            guard category.utf8.count <= MatchLimits.maxStringLength else { return }
            remoteCategory = category
            remoteChose = choseFlag
            // Relay duels start without waiting for hello (the host just sent config).
            if isHost, didHandshake, link == nil {
                if gameBegun { sendConfig() } else { tryStartHost() }
            }
        case .rematch:
            // The opponent wants a rematch. If we already asked, restart now;
            // otherwise surface the offer. Ignore once a new game has begun.
            guard phase == .finished else { break }
            opponentWantsRematch = true
            if localWantsRematch { startRematch() }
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
                self.opponentDidLeave = true   // a rematch is no longer possible
                guard self.phase != .finished else { return }   // keep the results screen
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
