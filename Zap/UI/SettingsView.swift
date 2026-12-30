import SwiftUI
import MillerKit
import ZapCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    @Environment(\.dismiss) private var dismiss
    @State private var refreshing = false
    @State private var lastRefreshNote: String?
    @State private var packRequest: PackSheetRequest?

    var body: some View {
        NavigationStack {
            ZStack {
                ZapTheme.background.ignoresSafeArea()
                List {
                    Section("Audio") {
                        Toggle("Sound Effects", isOn: $sound.soundEnabled)
                            .accessibilityIdentifier("settings.soundToggle")
                        Toggle("Music", isOn: $sound.musicEnabled)
                            .accessibilityIdentifier("settings.musicToggle")
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    LoveThisAppSection(app: .zap)
                        .listRowBackground(Color.white.opacity(0.06))

                    Section("Category Packs") {
                        Button { packRequest = PackSheetRequest(slug: nil) } label: {
                            HStack {
                                Text("Packs and plans"); Spacer()
                                Text(packSummary).foregroundStyle(ZapTheme.inkDim)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(ZapTheme.inkDim)
                            }
                        }
                        .accessibilityIdentifier("settings.packs")
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Content") {
                        HStack {
                            Text("Categories"); Spacer()
                            Text("\(model.bank.categories.count)").foregroundStyle(ZapTheme.inkDim)
                                .accessibilityIdentifier("settings.categoryCount")
                        }
                        HStack {
                            Text("Questions"); Spacer()
                            Text("\(totalQuestions)").foregroundStyle(ZapTheme.inkDim)
                                .accessibilityIdentifier("settings.questionCount")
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
                        .accessibilityIdentifier("settings.refresh")
                        if let lastRefreshNote {
                            Text(lastRefreshNote).font(.caption).foregroundStyle(ZapTheme.inkDim)
                                .accessibilityIdentifier("settings.refreshNote")
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Game Center") {
                        HStack {
                            Text("Status"); Spacer()
                            Text(model.gameCenter.isAuthenticated ? "Signed in" : "Signed out")
                                .foregroundStyle(model.gameCenter.isAuthenticated ? ZapTheme.correct : ZapTheme.inkDim)
                                .accessibilityIdentifier("settings.gcStatus")
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Credits") {
                        VStack(alignment: .leading, spacing: 8) {
                            creditRow(role: "Game design & branding", name: "Marty Buck")
                            creditRow(role: "Sound design & original inspiration", name: "Austin Buck")
                            creditRow(role: "Development & music", name: "Blaine Miller")
                        }
                        .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Trivia questions")
                                .font(.subheadline.weight(.semibold))
                            Text("Provided by the Open Trivia Database, licensed under CC BY-SA 4.0.")
                                .font(.caption).foregroundStyle(ZapTheme.inkDim)
                            Link("opentdb.com", destination: URL(string: "https://opentdb.com")!)
                                .font(.caption.weight(.semibold)).foregroundStyle(ZapTheme.voltBlue)
                            Link("CC BY-SA 4.0 license", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
                                .font(.caption2).foregroundStyle(ZapTheme.inkDim)
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section {
                        Text("Zap — Electric Trivia")
                        Text("Version \(appVersion)").foregroundStyle(ZapTheme.inkDim)
                            .accessibilityIdentifier("settings.version")
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    // A row of its own, last: always here, for anyone, and well away from the rating row.
                    Section { SupportDisclosure(app: .zap, surface: .feedback).accessibilityIdentifier("settings.reportProblem") }
                        .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
                .foregroundStyle(ZapTheme.ink)
            }
            .packSheet($packRequest)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
        }
    }

    private func creditRow(role: LocalizedStringKey, name: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(role).font(.caption).foregroundStyle(ZapTheme.inkDim)
            Spacer(minLength: 8)
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.ink)
        }
    }

    private func refresh() async {
        refreshing = true
        let before = model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
        let bank = await model.store.refresh()
        model.bank = bank
        let after = bank.categories.reduce(0) { $0 + bank.questions(in: $1.id).count }
        refreshing = false
        lastRefreshNote = after > before ? String(localized: "Added \(after - before) new questions.") : String(localized: "You're up to date.")
    }

    private var packSummary: String {
        let store = PackStore.shared
        let unlocked = store.catalog.packs.filter { store.isUnlocked($0) }.count
        return "\(unlocked)/\(store.catalog.packs.count)"
    }

    private var totalQuestions: Int {
        model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
    }
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
}
