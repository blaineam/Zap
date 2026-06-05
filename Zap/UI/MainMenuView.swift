import SwiftUI
import ZapCore

struct MainMenuView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    @State private var showSettings = false
    @State private var boltPulse = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 20)
            logo
            Spacer(minLength: 8)
            VStack(spacing: 14) {
                menuButton("Solo Play", systemImage: "bolt.fill", tint: ZapTheme.voltYellow) {
                    model.route = .category(.solo)
                }
                menuButton("Pass N' Play", systemImage: "person.2.fill", tint: ZapTheme.voltBlue) {
                    model.route = .category(.passAndPlay)
                }
                menuButton("Play Online", systemImage: "globe", tint: ZapTheme.voltPurple) {
                    model.route = .online
                }
            }
            .padding(.horizontal, 32)
            .disabled(!model.contentReady)
            .opacity(model.contentReady ? 1 : 0.5)

            if !model.contentReady {
                ProgressView().tint(ZapTheme.voltYellow)
            }
            Spacer()
            footer
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .overlay(alignment: .topTrailing) {
            Button { sound.tap(); showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title2)
                    .foregroundStyle(ZapTheme.inkDim)
                    .padding()
            }
        }
        .overlay(alignment: .topLeading) {
            if model.gameCenter.isAuthenticated {
                Button { sound.tap(); AchievementsManager.shared.showDashboard() } label: {
                    Image(systemName: "trophy.fill")
                        .font(.title2)
                        .foregroundStyle(ZapTheme.voltYellow)
                        .padding()
                }
            }
        }
    }

    private var logo: some View {
        VStack(spacing: 4) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 72, weight: .black))
                .foregroundStyle(ZapTheme.voltYellow)
                .shadow(color: ZapTheme.voltYellow.opacity(0.8), radius: boltPulse ? 26 : 10)
                .scaleEffect(boltPulse ? 1.06 : 1)
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: boltPulse)
            Text("ZAP")
                .font(.system(size: 64, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .tracking(8)
            Text("ELECTRIC TRIVIA")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(ZapTheme.voltBlue)
                .tracking(6)
        }
        .onAppear { boltPulse = true }
    }

    private func menuButton(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            sound.tap()
            sound.play(.click)
            action()
        } label: {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(ZapButtonStyle(tint: tint))
    }

    private var footer: some View {
        VStack(spacing: 2) {
            Text("\(model.bank.categories.count) categories · \(totalQuestions) questions")
                .font(.caption2.weight(.medium))
                .foregroundStyle(ZapTheme.inkDim)
            if model.gameCenter.isAuthenticated, let name = model.gameCenter.localPlayer?.displayName {
                Text("Game Center: \(name)")
                    .font(.caption2)
                    .foregroundStyle(ZapTheme.inkDim.opacity(0.7))
            }
        }
        .padding(.bottom, 12)
    }

    private var totalQuestions: Int {
        model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
    }
}
