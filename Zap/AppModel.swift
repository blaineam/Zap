import SwiftUI
import Combine
import ZapCore

/// Root app state: the question bank (bundled + OTA), Game Center, and the
/// current navigation route. Held as a `@StateObject` at the app root and
/// passed down via `.environmentObject`.
@MainActor
final class AppModel: ObservableObject {
    @Published var bank = QuestionBank(packs: [])
    @Published var contentReady = false
    @Published var route: Route = .menu
    /// Screenshot scene `packs`: the category screen opens the pack sheet once on appear.
    var pendingPackSheet = false

    let store: ContentStore
    let gameCenter: GameCenterManager
    /// Turn-based Game Center events (turn taken / match ended / removed).
    let turnEvents: TurnEventHandler
    private var cancellables = Set<AnyCancellable>()

    enum Route: Equatable {
        case menu
        case category(GameMode)
        case game(GameConfig)
        case online
        case friends          // cross-play invite-by-link (Tether relay)
        case cardDraw         // screenshot/demo route — press-your-luck hero
        case results(Match)   // screenshot/demo route
    }

    /// `store`, `gameCenterPlatform`, `achievements` and `defaults` are test
    /// seams; production passes nothing and gets the bundle + OTA-backed store,
    /// the real Game Center local player and standard defaults.
    init(store: ContentStore? = nil,
         gameCenterPlatform: GameCenterPlatform? = nil,
         achievements: AchievementsManager? = nil,
         defaults: UserDefaults = .standard) {
        if let store {
            self.store = store
        } else {
            // App-bundle fallback packs live alongside the executable (the build
            // flattens Zap/Resources/content/*.json into the bundle). ContentStore
            // skips any non-pack JSON, so scanning the bundle root is safe.
            let bundled = Bundle.main.resourceURL
            let manifest = URL(string: "https://wemiller.com/apps/zap/content/manifest.json")
            self.store = ContentStore(config: .init(manifestURL: manifest, bundledPacksDirectory: bundled))
        }

        let gameCenter = GameCenterManager(platform: gameCenterPlatform)
        let achievements = achievements ?? AchievementsManager.shared
        self.gameCenter = gameCenter
        self.turnEvents = TurnEventHandler(
            ledger: ProcessedMatchLedger(defaults: defaults),
            localPlayerID: { [weak gameCenter] in gameCenter?.localPlayer?.id },
            recordResult: { [weak gameCenter] slot, match in
                Self.recordTurnBasedResult(localSlot: slot, match: match,
                                           achievements: achievements, gameCenter: gameCenter)
            })

        // Turn-based events from the other player's device. The handler is set
        // now; Game Center's listener is registered once sign-in succeeds.
        gameCenter.registerTurnListener { [weak self] event in
            await self?.turnEvents.handle(event)
        }

        // The player tapped a turn notification → open the online screen,
        // which opens that match.
        turnEvents.$openMatchRequest
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.route = .online }
            .store(in: &cancellables)

        // An accepted Game Center invite resolved into a live match → jump
        // straight to the online screen, which builds the realtime game.
        gameCenter.$pendingRealtimeMatch
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.route = .online }
            .store(in: &cancellables)
    }

    /// Fold a finished turn-based match into this device's stats,
    /// achievements and leaderboards. Only ever reached through
    /// `TurnEventHandler.recordCompletionIfNeeded`, which makes it once per
    /// match per player.
    static func recordTurnBasedResult(localSlot: PlayerSlot, match: Match,
                                      achievements: AchievementsManager, gameCenter: GameCenterManager?) {
        achievements.recordCompletedMatch(localSlot: localSlot, match: match, isVersus: true)
        // Turn-based online is head-to-head → a win goes to Most Wins.
        let won = (match.outcome == .player1Won && localSlot == .one) ||
                  (match.outcome == .player2Won && localSlot == .two)
        if won, let gameCenter { Task { await gameCenter.submitWin() } }
    }

    /// Load offline immediately so the user can play within a frame, then kick
    /// off the OTA refresh in the background and swap the bank in when newer
    /// content arrives.
    func bootstrap() async {
        bank = await store.loadOfflineBank()
        contentReady = !bank.isEmpty
        applyLaunchSceneIfNeeded()
        let refreshed = await store.refresh()
        if refreshed.categories.count >= bank.categories.count {
            bank = refreshed
        }
    }

    /// Capture-script hook: `-zapScene <name>` deep-links into a fixed screen
    /// with deterministic content for App Store screenshots. Called AFTER the
    /// bank loads so the game scene has categories to work with.
    func applyLaunchSceneIfNeeded(defaults: UserDefaults = .standard) {
        guard let scene = defaults.string(forKey: "zapScene") else { return }
        switch scene {
        case "menu": route = .menu
        case "category": route = .category(.solo)
        case "game":
            if let first = bank.categories.first {
                route = .game(GameConfig(categoryID: first.id, mode: .solo, seed: 0xCAFE))
            }
        case "packs":
            #if DEBUG
            PackStore.shared.enablePricePreview()
            pendingPackSheet = true
            #endif
            route = .category(.solo)
        case "online": route = .online
        case "friends": route = .friends
        case "draw": route = .cardDraw
        case "results": route = .results(Self.demoResultMatch(bank: bank))
        default: break
        }
    }

    /// A believable finished head-to-head match for the results scene — two
    /// named players, card-pot scores, and a clear winner (so the screen shows
    /// the winner glow + loser zap).
    static func demoResultMatch(bank: QuestionBank) -> Match {
        let cat = bank.categories.first?.id ?? "general"
        var p1 = Player(id: "demo.win", displayName: "Riley", colorHex: "FFD400")
        var p2 = Player(id: "demo.lose", displayName: "Casey", colorHex: "1FB6FF")
        Player.stampDistinctColors(p1: &p1, p2: &p2)
        var m = Match(categoryID: cat, totalRounds: 7, player1: p1, player2: p2, rangeSeed: 0xCAFE)
        let mine =   [3, 2, 0, 3, 1, 2, 3] // 14
        let theirs = [1, 0, 2, 3, 0, 2, 1] // 9
        for (i, p) in mine.enumerated() {
            m.answersByPlayer[.one]?.append(.init(questionID: UUID(), roundIndex: i,
                chosenIndex: 0, correct: p > 0, secondsTaken: 2, pointsAwarded: p))
        }
        for (i, p) in theirs.enumerated() {
            m.answersByPlayer[.two]?.append(.init(questionID: UUID(), roundIndex: i,
                chosenIndex: 0, correct: p > 0, secondsTaken: 2, pointsAwarded: p))
        }
        m.outcome = .player1Won
        return m
    }
}

/// How a local match is played. Online + iMessage are handled separately.
enum GameMode: String, Equatable {
    case solo
    case passAndPlay
}

/// Everything needed to start a local match.
struct GameConfig: Equatable {
    var categoryID: String
    var mode: GameMode
    var totalRounds: Int = 7
    var seed: UInt64 = GameConfig.newSeed()

    /// A fresh match seed. Random in production; the fixed `-UITestSeed`
    /// under UI-test mode (DEBUG only) so card grids are predictable.
    static func newSeed() -> UInt64 {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.seed }
        #endif
        return .random(in: .min ... .max)
    }

    /// The seed for "Play Again" after a match seeded `previous`. Must differ
    /// so RootView's `.id(config.seed)` rebuilds the game; under UI-test mode
    /// it is the next seed, keeping the rematch deterministic too.
    static func replaySeed(after previous: UInt64) -> UInt64 {
        #if DEBUG
        if UITestMode.isActive { return previous &+ 1 }
        #endif
        return .random(in: .min ... .max)
    }

    /// True for game modes where both players share the same device and history
    /// tracking should be applied to avoid repeating recently-seen questions.
    var isLocalPlay: Bool { mode == .solo || mode == .passAndPlay }
}
