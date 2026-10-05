import Foundation
import GameKit
import UIKit
import ZapCore

/// Persists lifetime stats and reports Game Center achievements after each
/// completed match. Stats survive even when Game Center is signed out; reports
/// are sent only when authenticated. Shared singleton (like SoundManager).
@MainActor
final class AchievementsManager: ObservableObject {
    static let shared = AchievementsManager()

    private let key = "zap.stats.v1"
    private let defaults: UserDefaults
    @Published private(set) var stats: StatsSnapshot

    /// `defaults` is injectable for tests; production uses `shared` (standard defaults).
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(StatsSnapshot.self, from: data) {
            stats = decoded
        } else {
            stats = StatsSnapshot()
        }
    }

    /// Fold a finished match into stats and report progress to Game Center.
    /// `isVersus` = online / realtime / pass-and-play (counts toward wins).
    func recordCompletedMatch(localSlot: PlayerSlot, match: Match, isVersus: Bool) {
        var snapshot = stats
        let reports = AchievementEngine.evaluate(localSlot: localSlot, match: match, isVersus: isVersus, stats: &snapshot)
        stats = snapshot
        persist()
        // Press-your-luck leaderboards from this match's draws, plus solo high score.
        let card = AchievementEngine.playResult(answers: match.answersByPlayer[localSlot] ?? [])
        let soloScore = isVersus ? 0 : match.score(for: localSlot)
        Task {
            await report(reports)
            await submitCardLeaderboards(bigRound: card.biggestRound, luckyStreak: card.longestLuckyStreak, soloHigh: soloScore)
        }
    }

    private func submitCardLeaderboards(bigRound: Int, luckyStreak: Int, soloHigh: Int) async {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        if bigRound > 0 {
            try? await GKLeaderboard.submitScore(bigRound, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [AchievementEngine.Leaderboard.bigRound])
        }
        if luckyStreak > 0 {
            try? await GKLeaderboard.submitScore(luckyStreak, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [AchievementEngine.Leaderboard.luckyStreak])
        }
        if soloHigh > 0 {
            try? await GKLeaderboard.submitScore(soloHigh, context: 0, player: GKLocalPlayer.local,
                                                 leaderboardIDs: [AchievementEngine.Leaderboard.soloHigh])
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(stats) {
            defaults.set(data, forKey: key)
        }
    }

    private func report(_ reports: [AchievementReport]) async {
        guard GKLocalPlayer.local.isAuthenticated, !reports.isEmpty else { return }
        let achievements: [GKAchievement] = reports.map { r in
            let a = GKAchievement(identifier: r.id)
            a.percentComplete = r.percentComplete
            a.showsCompletionBanner = true
            return a
        }
        try? await GKAchievement.report(achievements)
    }

    /// Present the Game Center dashboard (achievements + leaderboards).
    func showDashboard(state: GKGameCenterViewControllerState = .achievements) {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        let vc = GKGameCenterViewController(state: state)
        let delegate = DashboardDelegate.shared
        vc.gameCenterDelegate = delegate
        UIApplication.shared.firstKeyWindow?.rootViewController?.present(vc, animated: true)
    }
}

/// Retained delegate that dismisses the Game Center dashboard.
private final class DashboardDelegate: NSObject, GKGameCenterControllerDelegate {
    static let shared = DashboardDelegate()
    func gameCenterViewControllerDidFinish(_ gameCenterViewController: GKGameCenterViewController) {
        gameCenterViewController.dismiss(animated: true)
    }
}
