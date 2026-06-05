import Foundation
import GameKit
import UIKit
import ZapCore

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

    init() {}

    func authenticate() async {
        if GKLocalPlayer.local.isAuthenticated {
            isAuthenticated = true
            localPlayer = Player(id: GKLocalPlayer.local.gamePlayerID,
                                 displayName: GKLocalPlayer.local.displayName)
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
                if GKLocalPlayer.local.isAuthenticated {
                    self.isAuthenticated = true
                    self.localPlayer = Player(id: GKLocalPlayer.local.gamePlayerID,
                                              displayName: GKLocalPlayer.local.displayName)
                } else {
                    self.lastError = error?.localizedDescription
                }
                guardBox.resumeIfNeeded(cont)
            }
        }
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
        var p1: Player, p2: Player
        if localPlayer.id <= opp.id { p1 = localPlayer; p2 = opp } else { p1 = opp; p2 = localPlayer }
        Player.stampDistinctColors(p1: &p1, p2: &p2)
        let newMatch = Match(categoryID: categoryID, totalRounds: totalRounds, player1: p1, player2: p2)
        let data = try JSONEncoder().encode(newMatch)
        try await gkMatch.saveCurrentTurn(withMatch: data)
        return newMatch
    }

    /// Hand control to the opponent (or end the match if complete).
    func endTurn(_ gkMatch: GKTurnBasedMatch, match: Match) async throws {
        let data = try JSONEncoder().encode(match)
        if match.isComplete {
            let localId = GKLocalPlayer.local.gamePlayerID
            let localSlot = match.localPlayerSlot(matching: localId)
            let winningSlot: PlayerSlot?
            switch match.outcome {
            case .player1Won: winningSlot = .one
            case .player2Won: winningSlot = .two
            case .tied, .inProgress: winningSlot = nil
            }
            for participant in gkMatch.participants {
                guard let pid = participant.player?.gamePlayerID else { continue }
                let isLocal = pid == localId
                if let winningSlot {
                    participant.matchOutcome = isLocal
                        ? (localSlot == winningSlot ? .won : .lost)
                        : (localSlot == winningSlot ? .lost : .won)
                } else {
                    participant.matchOutcome = .tied
                }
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

    enum TurnEvent {
        case turnEnded(GKTurnBasedMatch)
        case matchEnded(GKTurnBasedMatch)
        case matchRemoved
    }

    func registerTurnListener(onEvent: @escaping @MainActor (TurnEvent) async -> Void) {
        self.onTurnEvent = onEvent
        if turnListener == nil {
            let listener = TurnListener(owner: self)
            turnListener = listener
            GKLocalPlayer.local.register(listener)
        }
    }

    @MainActor fileprivate var onTurnEvent: ((TurnEvent) async -> Void)?
    private var turnListener: TurnListener?

    enum GameCenterError: LocalizedError {
        case notAuthenticated
        var errorDescription: String? {
            switch self { case .notAuthenticated: return "Sign into Game Center to play online." }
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

private final class TurnListener: NSObject, GKLocalPlayerListener {
    weak var owner: GameCenterManager?
    init(owner: GameCenterManager) { self.owner = owner; super.init() }
    func player(_ player: GKPlayer, receivedTurnEventFor match: GKTurnBasedMatch, didBecomeActive: Bool) {
        let owner = self.owner
        Task { @MainActor in await owner?.onTurnEvent?(.turnEnded(match)) }
    }
    func player(_ player: GKPlayer, matchEnded match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in await owner?.onTurnEvent?(.matchEnded(match)) }
    }
    func player(_ player: GKPlayer, wantsToQuitMatch match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in await owner?.onTurnEvent?(.matchRemoved) }
    }
}
