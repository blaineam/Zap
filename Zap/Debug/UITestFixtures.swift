#if DEBUG
import Foundation
import GameKit
import UIKit
import ZapCore

/// Wiring for UI-test mode (`-UITestMode YES`, see `UITestMode` in Shared/).
/// DEBUG-only: the whole file is compiled out of Release builds.
///
/// Gives the ZapUITests suite a deterministic app:
///   • defaults wiped each launch (question history, stats, turn ledger,
///     rating counters all start empty), sound + music off, UIKit animations off;
///   • a fixture question bank — 3 categories × 10 questions whose correct
///     answer is always "Right n" — loaded from a scratch directory, with NO
///     manifest URL, so "Check for new questions" never touches the network;
///   • a stub Game Center player (`-UITestGameCenter signedIn|signedOut`) —
///     the real GKLocalPlayer authenticate handler is never installed.
@MainActor
enum UITestFixtures {
    static let categories: [TriviaCategory] = [
        TriviaCategory(id: "ui-science", title: "UI Science", symbol: "atom", accentHex: "1FB6FF"),
        TriviaCategory(id: "ui-history", title: "UI History", symbol: "building.columns.fill", accentHex: "FFD400"),
        TriviaCategory(id: "ui-sports", title: "UI Sports", symbol: "sportscourt.fill", accentHex: "FF3B6B"),
    ]
    static let questionsPerCategory = 10

    /// One fixture pack that locks `ui-sports`, so the paywall is testable with
    /// `-ZapUITestFree 1` (the app is otherwise hermetically unlocked).
    static let packCatalog = PackCatalog(packs: [
        CategoryPack(slug: "teamsports", categoryIDs: ["ui-sports"], symbol: "sportscourt.fill"),
    ])

    /// Reset persisted state before any manager reads it. Called from
    /// `ZapApp.init`, ahead of the lazily-built `@StateObject`s.
    static func prepare() {
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        UserDefaults.standard.set(false, forKey: "zap.soundEnabled")
        UserDefaults.standard.set(false, forKey: "zap.musicEnabled")
        UIView.setAnimationsEnabled(false)
    }

    static func makeAppModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ZapUITest", isDirectory: true)
        let packsDir = root.appendingPathComponent("packs", isDirectory: true)
        let cacheDir = root.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: packsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        for pack in packs() {
            if let data = try? JSONEncoder().encode(pack) {
                try? data.write(to: packsDir.appendingPathComponent("\(pack.category.id).json"))
            }
        }
        let store = ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: packsDir,
                                               cacheDirectory: cacheDir, preferredLanguages: ["en"]))
        return AppModel(store: store,
                        gameCenterPlatform: UITestGameCenterPlatform(signedIn: UITestMode.gameCenterSignedIn))
    }

    static func packs() -> [QuestionPack] {
        categories.enumerated().map { c, category in
            let questions = (1...questionsPerCategory).map { n in
                Question(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%06d%06d", c, n))!,
                         categoryID: category.id,
                         prompt: "\(category.title) question \(n)?",
                         answers: ["Right \(n)", "Wrong \(n)a", "Wrong \(n)b", "Wrong \(n)c"],
                         correctIndex: 0)
            }
            return QuestionPack(category: category, version: 1, questions: questions)
        }
    }
}

/// Stub local player: fixed identity, never touches GameKit.
@MainActor
final class UITestGameCenterPlatform: GameCenterPlatform {
    let isAuthenticated: Bool
    let playerID = "uitest.player"
    let displayName = "UI Tester"
    init(signedIn: Bool) { isAuthenticated = signedIn }
    func register(_ listener: GKLocalPlayerListener) {}
}
#endif
