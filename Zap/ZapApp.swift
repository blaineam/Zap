import SwiftUI
import ZapCore
import MillerKit

@main
struct ZapApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var sound = SoundManager.shared
    // .game gates: 5 launches / 2 days / 5 finished matches.
    @StateObject private var rating = RatingManager(gates: .game)
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // ZapUITests: deterministic fixture app (see UITestFixtures). Runs
        // before the @StateObject autoclosures, so every manager sees the
        // wiped defaults.
        if UITestMode.isActive {
            UITestFixtures.prepare()
            _model = StateObject(wrappedValue: UITestFixtures.makeAppModel())
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(sound)
                .environmentObject(rating)
                .preferredColorScheme(.dark)
                .uiTestDisablesAnimations()
                .task { rating.recordLaunch() }
                .task { PackWiring.start() }
                .task {
                    await model.bootstrap()
                    #if DEBUG
                    // UI tests: adopt the stub player's sign-in state; never
                    // install the real GKLocalPlayer handler, never start music.
                    if UITestMode.isActive {
                        if UITestMode.gameCenterSignedIn { model.gameCenter.didAuthenticate() }
                        return
                    }
                    #endif
                    await model.gameCenter.authenticate()
                    sound.startMusic() // initial launch (scenePhase already .active)
                }
                .onChange(of: scenePhase) { _, phase in
                    // Music plays ONLY while Zap is in the foreground. Pause it
                    // the moment we go inactive/background (app switcher, lock,
                    // another app) and resume on return — never play in the
                    // background.
                    switch phase {
                    case .active:
                        sound.startMusic()
                        PackWiring.refresh()
                    case .inactive, .background: sound.stopMusic()
                    @unknown default: sound.stopMusic()
                    }
                }
        }
    }
}

/// Switches between the menu and the active game flow. Screenshot scenes are
/// applied here when the capture script passes a `-zapScene` launch argument.
struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            switch model.route {
            case .menu:
                MainMenuView()
            case .category(let mode):
                CategoryPickerView(mode: mode)
            case .game(let config):
                GameView(config: config, bank: model.bank)
                    // Identity keyed to the match seed so "Play Again" (a new
                    // .game route with a fresh seed) rebuilds the view + its
                    // @StateObject instead of reusing the finished one.
                    .id(config.seed)
            case .online:
                GameCenterLobbyView()
            case .friends:
                FriendsLobbyView()
            case .cardDraw:
                CardDrawShowcase()
            case .results(let match):
                ResultsView(match: match, category: model.bank.category(match.categoryID),
                            onAgain: { model.route = .menu }, onMenu: { model.route = .menu })
            }
        }
    }
}
