import SwiftUI
import GameKit
import ZapCore

struct GameCenterLobbyView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager

    enum Mode: String, CaseIterable {
        case live = "Live", turnBased = "Turn-Based"
        /// The raw value is an identifier; this is what the picker shows.
        var label: LocalizedStringKey {
            switch self {
            case .live: return "Live"
            case .turnBased: return "Turn-Based"
            }
        }
    }

    @State private var mode: Mode = .live
    @State private var selectedCategory: String?
    @State private var packRequest: PackSheetRequest?
    private let packs = PackStore.shared
    @State private var showMatchmaker = false
    @State private var showRealtimeMatchmaker = false
    @State private var online: OnlineGameViewModel?
    @State private var realtime: RealtimeGameViewModel?
    @State private var errorText: String?
    @State private var searching = false

    var body: some View {
        Group {
            if let online {
                OnlineGameView(vm: online, category: model.bank.category(online.match.categoryID),
                               onExit: { self.online = nil; model.route = .menu })
            } else if let realtime {
                RealtimeGameView(vm: realtime, category: model.bank.category(selectedCategory ?? ""),
                                 onExit: { self.realtime = nil })   // back to the lobby to find someone else
            } else {
                lobby
            }
        }
        .packSheet($packRequest)
        // An accepted invite resolved into a live match — start it. We're the
        // JOINER, so defer the category to the inviter (chose: false).
        .onReceive(model.gameCenter.$pendingRealtimeMatch.compactMap { $0 }) { gkMatch in
            guard realtime == nil, let local = model.gameCenter.localPlayer else { return }
            let category = selectedCategory ?? packs.defaultCategoryID(in: model.bank.categories) ?? "general"
            realtime = RealtimeGameViewModel(match: gkMatch, bank: model.bank,
                                             localPlayerId: local.id, preferredCategory: category, chose: false)
            model.gameCenter.pendingRealtimeMatch = nil
        }
        // Tapped a turn notification → open that match the usual way.
        .onReceive(model.turnEvents.$openMatchRequest.compactMap { $0 }) { handle in
            model.turnEvents.openMatchRequest = nil
            guard let gkMatch = handle as? GKTurnBasedMatch else { return }
            if let online, online.matchID == gkMatch.matchID { return }   // already showing it (the update refreshes it)
            guard online == nil, realtime == nil else { return }          // don't yank the player out of a game
            openTurnMatch(gkMatch, categoryID: selectedCategory ?? packs.defaultCategoryID(in: model.bank.categories) ?? "general")
        }
        // The opponent played / the match ended → refresh the open match.
        .onReceive(model.turnEvents.$latestUpdate.compactMap { $0 }) { update in
            guard let online, let gkMatch = update.handle as? GKTurnBasedMatch else { return }
            online.applyRemoteUpdate(update.match, gkMatch: gkMatch)
        }
        // The player removed the match from Game Center → close it.
        .onReceive(model.turnEvents.$removedMatchID.compactMap { $0 }) { id in
            if online?.matchID == id { online = nil }
        }
    }

    private var lobby: some View {
        VStack(spacing: 18) {
            header
            if !model.gameCenter.isAuthenticated {
                signedOut
            } else {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("lobby.modePicker")
                .padding(.horizontal, 36)
                Text(mode == .live
                     ? "Both players answer the same question live, racing the clock."
                     : "Take turns at your own pace — answer your set, then pass.")
                    .font(.caption).foregroundStyle(ZapTheme.inkDim)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("lobby.explainer")
                    .padding(.horizontal, 30)

                categoryGrid
                if searching {
                    VStack(spacing: 10) {
                        ProgressView().tint(ZapTheme.voltYellow)
                        Text("Finding an opponent…").font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                        Button("Cancel") { sound.tap(); cancelQuickMatch() }
                            .accessibilityIdentifier("lobby.cancel")
                            .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue)).padding(.horizontal, 60)
                    }
                } else if mode == .live {
                    VStack(spacing: 10) {
                        Button("Quick Match") { sound.tap(); startQuickMatch() }
                            .buttonStyle(ZapButtonStyle(tint: ZapTheme.wrong))
                            .accessibilityIdentifier("lobby.quickMatch")
                        Button("Invite a Friend") { sound.tap(); showRealtimeMatchmaker = true }
                            .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow))
                            .accessibilityIdentifier("lobby.invite")
                    }
                    .disabled(selectedCategory == nil).opacity(selectedCategory == nil ? 0.5 : 1).padding(.horizontal, 36)
                } else {
                    Button("Find a Match") { sound.tap(); showMatchmaker = true }
                        .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltPurple))
                        .accessibilityIdentifier("lobby.findMatch")
                        .disabled(selectedCategory == nil).opacity(selectedCategory == nil ? 0.5 : 1).padding(.horizontal, 36)
                }
            }
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(ZapTheme.wrong).padding(.horizontal)
            }
            Spacer()
        }
        .padding(.top, 8)
        .sheet(isPresented: $showMatchmaker) {
            MatchmakerView(onMatch: handleMatch, onError: { errorText = $0 })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showRealtimeMatchmaker) {
            RealtimeMatchmakerView(onMatch: handleRealtimeMatch,
                                   onCancel: {},
                                   onError: { errorText = $0 })
                .ignoresSafeArea()
        }
    }

    private var header: some View {
        ZStack {
            Text("Play Online")
                .font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(ZapTheme.ink)
            HStack {
                Button { sound.tap(); model.route = .menu } label: {
                    Image(systemName: "chevron.left").font(.title3.weight(.bold)).foregroundStyle(ZapTheme.inkDim)
                }
                .accessibilityIdentifier("lobby.back")
                Spacer()
            }.padding(.horizontal, 20)
        }
    }

    private var signedOut: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 44)).foregroundStyle(ZapTheme.inkDim)
            Text("Sign into Game Center in Settings to challenge friends.")
                .font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("lobby.signedOut")
                .padding(.horizontal, 32)
            Button("Try Again") { Task { await model.gameCenter.authenticate() } }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
                .accessibilityIdentifier("lobby.tryAgain")
                .padding(.horizontal, 60)
        }.padding(.top, 40)
    }

    private var categoryGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(model.bank.categories) { cat in
                    let selected = selectedCategory == cat.id
                    let accent = Color(hex: cat.accentHex)
                    let locked = !packs.isUnlocked(category: cat.id)
                    Button {
                        sound.tap()
                        // Checked when this player picks it; an invited player never picks, so never needs a pack.
                        if locked { packRequest = PackSheetRequest(slug: packs.catalog.pack(containing: cat.id)?.slug) }
                        else { selectedCategory = cat.id }
                    } label: {
                        HStack {
                            Image(systemName: cat.symbol).foregroundStyle(accent)
                            Text(cat.title).font(.footnote.weight(.bold)).foregroundStyle(ZapTheme.ink)
                                .lineLimit(1)
                            if locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(ZapTheme.inkDim) }
                        }
                        .opacity(locked ? 0.55 : 1)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(selected ? 0.14 : 0.05))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(selected ? 0.9 : 0), lineWidth: 2)))
                    }.buttonStyle(.plain)
                    .accessibilityIdentifier("lobby.category.\(cat.id)")
                    .uiTestValue(locked ? "locked" : (selected ? "selected" : ""))
                }
            }.padding(.horizontal, 20)
        }
    }

    /// Programmatic auto-match — no matchmaker UI, just drops you into a game
    /// with the next available player.
    private func startQuickMatch() {
        guard selectedCategory != nil, model.gameCenter.localPlayer != nil else { return }
        searching = true; errorText = nil
        model.gameCenter.quickMatch { gkMatch in
            searching = false
            if let gkMatch { handleRealtimeMatch(gkMatch) }
        }
    }

    private func cancelQuickMatch() {
        model.gameCenter.cancelMatchmaking()
        searching = false
    }

    private func handleRealtimeMatch(_ gkMatch: GKMatch) {
        showRealtimeMatchmaker = false
        guard let category = selectedCategory, let local = model.gameCenter.localPlayer else { return }
        // We started this match and picked the category (chose: true).
        realtime = RealtimeGameViewModel(match: gkMatch, bank: model.bank,
                                         localPlayerId: local.id, preferredCategory: category, chose: true)
    }

    private func handleMatch(_ gkMatch: GKTurnBasedMatch) {
        showMatchmaker = false
        guard let category = selectedCategory else { return }
        openTurnMatch(gkMatch, categoryID: category)
    }

    /// Resolve a turn-based match (fresh or existing) and show it. `categoryID`
    /// only matters for a brand-new match; existing ones carry their own.
    private func openTurnMatch(_ gkMatch: GKTurnBasedMatch, categoryID: String) {
        guard let local = model.gameCenter.localPlayer else { return }
        Task {
            do {
                let match = try await model.gameCenter.resolveMatch(
                    gkMatch, categoryID: categoryID, totalRounds: 7, localPlayer: local)
                online = OnlineGameViewModel(match: match, gkMatch: gkMatch, bank: model.bank,
                                             gameCenter: model.gameCenter, turnEvents: model.turnEvents,
                                             localPlayerId: local.id)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

/// Hosts GKTurnBasedMatchmakerViewController.
struct MatchmakerView: UIViewControllerRepresentable {
    let onMatch: (GKTurnBasedMatch) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> GKTurnBasedMatchmakerViewController {
        let request = GKMatchRequest()
        request.minPlayers = 2
        request.maxPlayers = 2
        let vc = GKTurnBasedMatchmakerViewController(matchRequest: request)
        vc.turnBasedMatchmakerDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: GKTurnBasedMatchmakerViewController, context: Context) {}

    final class Coordinator: NSObject, GKTurnBasedMatchmakerViewControllerDelegate {
        let parent: MatchmakerView
        init(_ parent: MatchmakerView) { self.parent = parent }
        func turnBasedMatchmakerViewControllerWasCancelled(_ vc: GKTurnBasedMatchmakerViewController) {
            vc.dismiss(animated: true)
        }
        func turnBasedMatchmakerViewController(_ vc: GKTurnBasedMatchmakerViewController, didFailWithError error: Error) {
            parent.onError(error.localizedDescription)
            vc.dismiss(animated: true)
        }
        func turnBasedMatchmakerViewController(_ vc: GKTurnBasedMatchmakerViewController, didFind match: GKTurnBasedMatch) {
            parent.onMatch(match)
            vc.dismiss(animated: true)
        }
    }
}

/// Single-question online gameplay view.
struct OnlineGameView: View {
    @ObservedObject var vm: OnlineGameViewModel
    let category: TriviaCategory?
    let onExit: () -> Void

    var body: some View {
        ZStack {
            switch vm.phase {
            case .finished:
                finished
            case .waitingForOpponent:
                waiting
            case .drawing(let grid):
                drawing(grid)
            default:
                play
            }
            ZapEffectsView(controller: vm.effects)
        }
    }

    private var play: some View {
        VStack(spacing: 16) {
            HStack {
                Button { onExit() } label: { Image(systemName: "xmark").foregroundStyle(ZapTheme.inkDim).padding(8) }
                Spacer()
                Text("Your turn · \(min(vm.localRound + 1, vm.match.totalRounds))/\(vm.match.totalRounds)")
                    .font(.callout.weight(.bold)).foregroundStyle(ZapTheme.ink)
                Spacer()
                Text("\(Int(ceil(vm.timeRemaining)))s").font(.callout.weight(.heavy))
                    .foregroundStyle(vm.timeRemaining <= 4 ? ZapTheme.wrong : ZapTheme.voltYellow)
            }.padding(.horizontal, 20)

            HStack {
                Text("You \(vm.localScore)").foregroundStyle(vm.localColor)
                Spacer()
                Text("\(vm.opponentName) \(vm.opponentScore)").foregroundStyle(ZapTheme.inkDim)
            }.font(.subheadline.weight(.bold)).padding(.horizontal, 24)

            Spacer()
            Text(vm.currentQuestion?.prompt ?? "")
                .font(.system(size: 23, weight: .heavy, design: .rounded))
                .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.center)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.06)))
                .padding(.horizontal, 20)
            Spacer()
            VStack(spacing: 12) {
                ForEach(Array((vm.currentQuestion?.answers ?? []).enumerated()), id: \.offset) { i, text in
                    answerTile(i, text)
                }
            }.padding(.horizontal, 20).padding(.bottom, 16)
        }
    }

    /// The press-your-luck card phase, earned by a correct answer.
    private func drawing(_ grid: CardGrid) -> some View {
        VStack(spacing: 16) {
            HStack {
                Button { onExit() } label: { Image(systemName: "xmark").foregroundStyle(ZapTheme.inkDim).padding(8) }
                Spacer()
                Text("Your turn · \(min(vm.localRound + 1, vm.match.totalRounds))/\(vm.match.totalRounds)")
                    .font(.callout.weight(.bold)).foregroundStyle(ZapTheme.ink)
                Spacer()
                Color.clear.frame(width: 28, height: 28)
            }.padding(.horizontal, 20)
            HStack {
                Text("You \(vm.localScore)").foregroundStyle(vm.localColor)
                Spacer()
                Text("\(vm.opponentName) \(vm.opponentScore)").foregroundStyle(ZapTheme.inkDim)
            }.font(.subheadline.weight(.bold)).padding(.horizontal, 24)
            Spacer(minLength: 0)
            CardDrawView(grid: grid, accent: vm.localColor,
                         onComplete: { s, b, p in vm.completeDraw(slots: s, busted: b, pot: p) },
                         effects: vm.effects)
            Spacer(minLength: 0)
        }
    }

    private func answerTile(_ index: Int, _ text: String) -> some View {
        let correctIndex = vm.currentQuestion?.correctIndex
        let isCorrect = vm.isRevealing && index == correctIndex
        let isWrong = vm.isRevealing && index == vm.selectedIndex && index != correctIndex
        let fill: Color = isCorrect ? ZapTheme.correct.opacity(0.85) : isWrong ? ZapTheme.wrong.opacity(0.85) : Color.white.opacity(0.07)
        return Button { vm.answer(index: index) } label: {
            HStack { Text(text).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(ZapTheme.ink); Spacer() }
                .padding(.horizontal, 18).padding(.vertical, 16).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 16).fill(fill))
        }.buttonStyle(.plain).disabled(vm.isRevealing)
    }

    private var waiting: some View {
        VStack(spacing: 16) {
            Image(systemName: "hourglass").font(.system(size: 54)).foregroundStyle(ZapTheme.voltBlue)
            Text("Turn sent!").font(.title2.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("Waiting for \(vm.opponentName) to answer.\nYou scored \(vm.localScore) this round.")
                .multilineTextAlignment(.center).foregroundStyle(ZapTheme.inkDim)
            Button("Back to Menu", action: onExit).buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow)).padding(.horizontal, 50)
        }.padding()
    }

    private var finished: some View {
        ResultsView(match: vm.match, category: category, onAgain: onExit, onMenu: onExit)
    }
}
