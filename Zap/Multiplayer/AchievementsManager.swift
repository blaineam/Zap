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
    @Published private(set) var stats: StatsSnapshot

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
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
        Task { await report(reports) }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(stats) {
            UserDefaults.standard.set(data, forKey: key)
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
