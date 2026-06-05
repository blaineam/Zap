import SwiftUI
import ZapCore

@main
struct ZapApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var sound = SoundManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(sound)
                .preferredColorScheme(.dark)
                .task {
                    await model.bootstrap()
                    await model.gameCenter.authenticate()
                    sound.startMusic()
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
            case .online:
                GameCenterLobbyView()
            }
        }
    }
}
