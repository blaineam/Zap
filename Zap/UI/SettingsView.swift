import SwiftUI
import ZapCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    @Environment(\.dismiss) private var dismiss
    @State private var refreshing = false
    @State private var lastRefreshNote: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ZapTheme.background.ignoresSafeArea()
                List {
                    Section("Audio") {
                        Toggle("Sound Effects", isOn: $sound.soundEnabled)
                        Toggle("Music", isOn: $sound.musicEnabled)
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Content") {
                        HStack {
                            Text("Categories"); Spacer()
                            Text("\(model.bank.categories.count)").foregroundStyle(ZapTheme.inkDim)
                        }
                        HStack {
                            Text("Questions"); Spacer()
                            Text("\(totalQuestions)").foregroundStyle(ZapTheme.inkDim)
                        }
                        Button {
                            Task { await refresh() }
                        } label: {
                            HStack {
                                Text("Check for new questions")
                                Spacer()
                                if refreshing { ProgressView() }
                            }
                        }
                        if let lastRefreshNote {
                            Text(lastRefreshNote).font(.caption).foregroundStyle(ZapTheme.inkDim)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Game Center") {
                        HStack {
                            Text("Status"); Spacer()
                            Text(model.gameCenter.isAuthenticated ? "Signed in" : "Signed out")
                                .foregroundStyle(model.gameCenter.isAuthenticated ? ZapTheme.correct : ZapTheme.inkDim)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section {
                        Text("Zap — Electric Trivia")
                        Text("Version \(appVersion)").foregroundStyle(ZapTheme.inkDim)
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
                .foregroundStyle(ZapTheme.ink)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func refresh() async {
        refreshing = true
        let before = model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
        let bank = await model.store.refresh()
        model.bank = bank
        let after = bank.categories.reduce(0) { $0 + bank.questions(in: $1.id).count }
        refreshing = false
        lastRefreshNote = after > before ? "Added \(after - before) new questions." : "You're up to date."
    }

    private var totalQuestions: Int {
        model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
    }
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
}
