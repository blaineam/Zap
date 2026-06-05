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

    let store: ContentStore
    let gameCenter = GameCenterManager()
    private var cancellables = Set<AnyCancellable>()

    enum Route: Equatable {
        case menu
        case category(GameMode)
        case game(GameConfig)
        case online
        case cardDraw         // screenshot/demo route — press-your-luck hero
        case results(Match)   // screenshot/demo route
    }

    init() {
        // App-bundle fallback packs live alongside the executable (the build
        // flattens Zap/Resources/content/*.json into the bundle). ContentStore
        // skips any non-pack JSON, so scanning the bundle root is safe.
        let bundled = Bundle.main.resourceURL
        let manifest = URL(string: "https://wemiller.com/apps/zap/content/manifest.json")
        store = ContentStore(config: .init(manifestURL: manifest, bundledPacksDirectory: bundled))

        // An accepted Game Center invite resolved into a live match → jump
        // straight to the online screen, which builds the realtime game.
        gameCenter.$pendingRealtimeMatch
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.route = .online }
            .store(in: &cancellables)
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
    func applyLaunchSceneIfNeeded() {
        guard let scene = UserDefaults.standard.string(forKey: "zapScene") else { return }
        switch scene {
        case "menu": route = .menu
        case "category": route = .category(.solo)
        case "game":
            if let first = bank.categories.first {
                route = .game(GameConfig(categoryID: first.id, mode: .solo, seed: 0xCAFE))
            }
        case "online": route = .online
        case "draw": route = .cardDraw
        case "results": route = .results(Self.demoResultMatch(bank: bank))
        default: break
        }
    }

    /// A believable finished solo match for the results screenshot scene.
    static func demoResultMatch(bank: QuestionBank) -> Match {
        let cat = bank.categories.first?.id ?? "general"
        var m = Match(categoryID: cat, totalRounds: 7, player1: .localGuest, player2: .localGuest, rangeSeed: 0xCAFE)
        let pts = [200, 180, 160, 0, 190, 150, 170] // 6 correct, 1 missed → 1050
        for (i, p) in pts.enumerated() {
            m.answersByPlayer[.one]?.append(.init(questionID: UUID(), roundIndex: i,
                chosenIndex: p > 0 ? 0 : 1, correct: p > 0, secondsTaken: 2, pointsAwarded: p))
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
    var seed: UInt64 = .random(in: .min ... .max)
}
