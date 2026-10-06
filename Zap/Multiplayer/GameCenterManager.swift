import Foundation
import GameKit
import UIKit
import ZapCore

/// The local-player surface `GameCenterManager` needs for sign-in state and
/// listener registration. Production uses `GKLocalPlayer.local`; tests pass a
/// fake to check the listener is registered once, after authentication.
@MainActor
protocol GameCenterPlatform: AnyObject {
    var isAuthenticated: Bool { get }
    var playerID: String { get }
    var displayName: String { get }
    func register(_ listener: GKLocalPlayerListener)
}

@MainActor
final class LiveGameCenterPlatform: GameCenterPlatform {
    var isAuthenticated: Bool { GKLocalPlayer.local.isAuthenticated }
    var playerID: String { GKLocalPlayer.local.gamePlayerID }
    var displayName: String { GKLocalPlayer.local.displayName }
    func register(_ listener: GKLocalPlayerListener) { GKLocalPlayer.local.register(listener) }
}

/// Wraps GKLocalPlayer authentication and GKTurnBasedMatch matchmaking for
/// Zap's online mode. Match state is serialized as a Codable `Match` → Data and
/// stored by Game Center (no backend). Modeled on Pinline's manager.
@MainActor
final class GameCenterManager: ObservableObject {

    // Leaderboard IDs — single source of truth lives in ZapCore so the app +
    // ASC config can't drift. The four boards for the press-your-luck design:
    // head-to-head wins, solo high score, biggest single round, longest lucky
    // streak (cards flipped in a round without a Zap).
    static let winsLeaderboardID        = AchievementEngine.Leaderboard.wins
    static let soloHighLeaderboardID    = AchievementEngine.Leaderboard.soloHigh
    static let bigRoundLeaderboardID    = AchievementEngine.Leaderboard.bigRound
    static let luckyStreakLeaderboardID = AchievementEngine.Leaderboard.luckyStreak

    @Published var isAuthenticated = false
    @Published var localPlayer: Player?
    @Published var lastError: String?
    /// A live match resolved from an accepted invite — the UI navigates to it.
    @Published var pendingRealtimeMatch: GKMatch?

    private let platform: GameCenterPlatform

    init(platform: GameCenterPlatform? = nil) {
        self.platform = platform ?? LiveGameCenterPlatform()
    }

    func authenticate() async {
        #if DEBUG
        // UI tests (stub player): never install the real GKLocalPlayer
        // handler — it can present the system sign-in sheet.
        if UITestMode.isActive {
            if platform.isAuthenticated { didAuthenticate() }
            return
        }
        #endif
        if platform.isAuthenticated {
            didAuthenticate()
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let guardBox = ResumeOnce()
            GKLocalPlayer.local.authenticateHandler = { [weak self] vc, error in
                if let vc {
                    UIApplication.shared.firstKeyWindow?.rootViewController?.present(vc, animated: true)
                    return
                }
                guard let self else { guardBox.resumeIfNeeded(cont); return }
                if self.platform.isAuthenticated {
                    self.didAuthenticate()
                } else {
                    self.lastError = error?.localizedDescription
                }
                guardBox.resumeIfNeeded(cont)
            }
        }
    }

    /// Local-player authentication succeeded (first sign-in, or Game Center
    /// re-calling the auth handler on foreground / re-auth). Publishes the
    /// player and registers the one listener — invites AND turn-based events —
    /// exactly once however often this runs.
    func didAuthenticate() {
        isAuthenticated = true
        localPlayer = Player(id: platform.playerID, displayName: platform.displayName)
        registerListenerIfNeeded()
    }

    /// Turn a GKTurnBasedMatch (fresh or resumed) into a domain `Match`. New
    /// matches get a fresh `Match` seeded + persisted so the opponent receives
    /// initial state. Slot assignment is deterministic (lexically-smaller
    /// gamePlayerID → player1) so both devices converge identically — which is
    /// what makes the seeded question order agree on both ends.
    func resolveMatch(_ gkMatch: GKTurnBasedMatch, categoryID: String, totalRounds: Int, localPlayer: Player) async throws -> Match {
        if let data = gkMatch.matchData, !data.isEmpty {
            return try JSONDecoder().decode(Match.self, from: data)
        }
        guard let oppPlayer = gkMatch.participants.first(where: { $0.player?.gamePlayerID != localPlayer.id })?.player,
              !oppPlayer.gamePlayerID.isEmpty else {
            throw GameCenterError.notAuthenticated
        }
        let opp = Player(id: oppPlayer.gamePlayerID,
                         displayName: oppPlayer.displayName.isEmpty ? "Opponent" : oppPlayer.displayName)
        let (p1, p2) = Self.assignSlots(local: localPlayer, opponent: opp)
        let newMatch = Match(categoryID: categoryID, totalRounds: totalRounds, player1: p1, player2: p2)
        let data = try JSONEncoder().encode(newMatch)
        try await gkMatch.saveCurrentTurn(withMatch: data)
        return newMatch
    }

    /// Deterministic slot assignment for a fresh turn-based match: the
    /// lexically-smaller gamePlayerID is player1 on BOTH devices, then the two
    /// get distinct accent colours.
    static func assignSlots(local: Player, opponent: Player) -> (player1: Player, player2: Player) {
        var p1: Player, p2: Player
        if local.id <= opponent.id { p1 = local; p2 = opponent } else { p1 = opponent; p2 = local }
        Player.stampDistinctColors(p1: &p1, p2: &p2)
        return (p1, p2)
    }

    /// The Game Center outcome for one participant of a completed match, seen
    /// from the device whose player id is `localId`.
    static func participantOutcome(match: Match, localId: String, participantId: String) -> GKTurnBasedMatch.Outcome {
        let localSlot = match.localPlayerSlot(matching: localId)
        let winningSlot: PlayerSlot?
        switch match.outcome {
        case .player1Won: winningSlot = .one
        case .player2Won: winningSlot = .two
        case .tied, .inProgress: winningSlot = nil
        }
        guard let winningSlot else { return .tied }
        let isLocal = participantId == localId
        return isLocal
            ? (localSlot == winningSlot ? .won : .lost)
            : (localSlot == winningSlot ? .lost : .won)
    }

    /// Hand control to the opponent (or end the match if complete).
    func endTurn(_ gkMatch: GKTurnBasedMatch, match: Match) async throws {
        let data = try JSONEncoder().encode(match)
        if match.isComplete {
            let localId = GKLocalPlayer.local.gamePlayerID
            for participant in gkMatch.participants {
                guard let pid = participant.player?.gamePlayerID else { continue }
                participant.matchOutcome = Self.participantOutcome(match: match, localId: localId, participantId: pid)
            }
            try await gkMatch.endMatchInTurn(withMatch: data)
            return
        }
        let next = gkMatch.participants.filter { $0.player?.gamePlayerID != GKLocalPlayer.local.gamePlayerID }
        try await gkMatch.endTurn(withNextParticipants: next, turnTimeout: GKTurnTimeoutDefault, match: data)
    }

    func submitWin() async {
        guard isAuthenticated else { return }
        try? await GKLeaderboard.submitScore(1, context: 0, player: GKLocalPlayer.local,
                                             leaderboardIDs: [Self.winsLeaderboardID])
    }

    /// Solo high-score board (solo mode only — versus games go to `submitWin`).
    func submitSoloHigh(_ score: Int) async {
        guard isAuthenticated else { return }
        try? await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local,
                                             leaderboardIDs: [Self.soloHighLeaderboardID])
    }

    /// Press-your-luck boards, fed by the card engine after a match.
    func submitBigRound(_ points: Int) async {
        guard isAuthenticated, points > 0 else { return }
        try? await GKLeaderboard.submitScore(points, context: 0, player: GKLocalPlayer.local,
                                             leaderboardIDs: [Self.bigRoundLeaderboardID])
    }

    func submitLuckyStreak(_ cards: Int) async {
        guard isAuthenticated, cards > 0 else { return }
        try? await GKLeaderboard.submitScore(cards, context: 0, player: GKLocalPlayer.local,
                                             leaderboardIDs: [Self.luckyStreakLeaderboardID])
    }

    /// Route turn-based events (turn taken, match ended, match removed) to
    /// `onEvent`. Set by `AppModel` at launch, BEFORE authentication; the Game
    /// Center listener itself is registered once auth succeeds
    /// (`didAuthenticate`). Events Game Center queued while the app wasn't
    /// running are delivered after that registration.
    func registerTurnListener(onEvent: @escaping @MainActor (TurnEvent) async -> Void) {
        self.onTurnEvent = onEvent
        registerListenerIfNeeded()
    }

    /// Register the Game Center listener once authenticated. THIS is what makes
    /// incoming invites and turn-based events work — without it, accepting a
    /// friend's invite (or tapping its notification, which launches the app)
    /// goes nowhere. Guarded so re-auth never registers a second listener.
    func registerListenerIfNeeded() {
        guard listener == nil, platform.isAuthenticated else { return }
        let l = GameCenterListener(owner: self)
        listener = l
        platform.register(l)
    }

    /// True once the Game Center listener is registered (test seam).
    var isListenerRegistered: Bool { listener != nil }

    /// Hand a turn-based event to the registered handler (the listener calls
    /// this; tests call it directly).
    func dispatch(_ event: TurnEvent) async {
        await onTurnEvent?(event)
    }

    /// Auto-match into a live game with no matchmaker UI — the fastest way in.
    @MainActor func quickMatch(completion: @escaping (GKMatch?) -> Void) {
        let request = GKMatchRequest()
        request.minPlayers = 2; request.maxPlayers = 2
        GKMatchmaker.shared().findMatch(for: request) { match, error in
            Task { @MainActor in
                if let error { self.lastError = error.localizedDescription }
                completion(match)
            }
        }
    }

    @MainActor func cancelMatchmaking() { GKMatchmaker.shared().cancel() }

    /// A friend's real-time invite was accepted (often by tapping its
    /// notification). Resolve it into a live `GKMatch` and hand it to the UI.
    @MainActor func acceptInvite(_ invite: GKInvite) {
        GKMatchmaker.shared().match(for: invite) { [weak self] match, error in
            Task { @MainActor in
                if let match { self?.pendingRealtimeMatch = match }
                else { self?.lastError = error?.localizedDescription ?? String(localized: "Couldn't join the match.") }
            }
        }
    }

    /// The player chose friends to play in the Game Center UI — present the
    /// matchmaker preloaded with them.
    @MainActor func startMatch(withRecipients recipients: [GKPlayer]) {
        let request = GKMatchRequest()
        request.minPlayers = 2; request.maxPlayers = 2
        request.recipients = recipients
        guard let vc = GKMatchmakerViewController(matchRequest: request) else { return }
        let delegate = InviteMatchDelegate(owner: self)
        inviteDelegate = delegate
        vc.matchmakerDelegate = delegate
        topViewController()?.present(vc, animated: true)
    }

    @MainActor private func topViewController() -> UIViewController? {
        var top = UIApplication.shared.firstKeyWindow?.rootViewController
        while let p = top?.presentedViewController { top = p }
        return top
    }

    private var onTurnEvent: (@MainActor (TurnEvent) async -> Void)?
    private var listener: GameCenterListener?
    private var inviteDelegate: InviteMatchDelegate?

    enum GameCenterError: LocalizedError {
        case notAuthenticated
        var errorDescription: String? {
            switch self { case .notAuthenticated: return String(localized: "Sign into Game Center to play online.") }
        }
    }
}

extension UIApplication {
    var firstKeyWindow: UIWindow? {
        connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: { $0.isKeyWindow })
    }
}

private final class ResumeOnce {
    private var resumed = false
    func resumeIfNeeded(_ cont: CheckedContinuation<Void, Never>) {
        if resumed { return }
        resumed = true
        cont.resume()
    }
}

private final class GameCenterListener: NSObject, GKLocalPlayerListener {
    weak var owner: GameCenterManager?
    init(owner: GameCenterManager) { self.owner = owner; super.init() }

    // MARK: Invites (real-time + recipient picks)
    func player(_ player: GKPlayer, didAccept invite: GKInvite) {
        Task { @MainActor in self.owner?.acceptInvite(invite) }
    }
    func player(_ player: GKPlayer, didRequestMatchWithRecipients recipientPlayers: [GKPlayer]) {
        Task { @MainActor in self.owner?.startMatch(withRecipients: recipientPlayers) }
    }

    // MARK: Turn-based events
    func player(_ player: GKPlayer, receivedTurnEventFor match: GKTurnBasedMatch, didBecomeActive: Bool) {
        let owner = self.owner
        Task { @MainActor in await owner?.dispatch(.turnReceived(match, didBecomeActive: didBecomeActive)) }
    }
    func player(_ player: GKPlayer, matchEnded match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in await owner?.dispatch(.matchEnded(match)) }
    }
    func player(_ player: GKPlayer, wantsToQuitMatch match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in await owner?.dispatch(.matchRemoved(match)) }
    }
}

/// Presents the GKMatchmaker UI when starting a match with chosen recipients,
/// handing the resolved live match back to the manager.
private final class InviteMatchDelegate: NSObject, GKMatchmakerViewControllerDelegate {
    weak var owner: GameCenterManager?
    init(owner: GameCenterManager) { self.owner = owner }
    func matchmakerViewControllerWasCancelled(_ vc: GKMatchmakerViewController) { vc.dismiss(animated: true) }
    func matchmakerViewController(_ vc: GKMatchmakerViewController, didFailWithError error: Error) {
        vc.dismiss(animated: true); Task { @MainActor in self.owner?.lastError = error.localizedDescription }
    }
    func matchmakerViewController(_ vc: GKMatchmakerViewController, didFind match: GKMatch) {
        vc.dismiss(animated: true); Task { @MainActor in self.owner?.pendingRealtimeMatch = match }
    }
}
