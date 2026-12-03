import SwiftUI
import GameKit
import UIKit
import ZapCore

/// Approximate display corner radius, aligned to the device. App-Store-safe
/// (no private API) — keyed off the idiom; `.continuous` gives the squircle that
/// matches Apple hardware.
enum ScreenCorner {
    static var radius: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 18 : 55 }
}

/// A glowing border that hugs the screen edges with rounded corners matching the
/// device — signals "you're watching your opponent's draw" (and bust).
struct DeviceEdgeBorder: View {
    let color: Color
    var lineWidth: CGFloat = 6
    @State private var pulse = false
    var body: some View {
        RoundedRectangle(cornerRadius: ScreenCorner.radius, style: .continuous)
            .strokeBorder(color, lineWidth: lineWidth)
            .shadow(color: color.opacity(0.8), radius: 14)
            .opacity(pulse ? 1 : 0.5)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

/// Presents the real-time matchmaker (GKMatchmakerViewController) and returns a
/// connected `GKMatch`.
struct RealtimeMatchmakerView: UIViewControllerRepresentable {
    let onMatch: (GKMatch) -> Void
    let onCancel: () -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> GKMatchmakerViewController {
        let request = GKMatchRequest()
        request.minPlayers = 2
        request.maxPlayers = 2
        // Failable only if the request is malformed; ours is a fixed 2-player
        // request, so this is safe to unwrap.
        let vc = GKMatchmakerViewController(matchRequest: request)!
        vc.matchmakerDelegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: GKMatchmakerViewController, context: Context) {}

    final class Coordinator: NSObject, GKMatchmakerViewControllerDelegate {
        let parent: RealtimeMatchmakerView
        init(_ parent: RealtimeMatchmakerView) { self.parent = parent }
        func matchmakerViewControllerWasCancelled(_ vc: GKMatchmakerViewController) {
            vc.dismiss(animated: true); parent.onCancel()
        }
        func matchmakerViewController(_ vc: GKMatchmakerViewController, didFailWithError error: Error) {
            vc.dismiss(animated: true); parent.onError(error.localizedDescription)
        }
        func matchmakerViewController(_ vc: GKMatchmakerViewController, didFind match: GKMatch) {
            vc.dismiss(animated: true); parent.onMatch(match)
        }
    }
}

/// Live real-time duel UI.
struct RealtimeGameView: View {
    @ObservedObject var vm: RealtimeGameViewModel
    let category: TriviaCategory?
    let onExit: () -> Void

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            switch vm.phase {
            case .connecting: connecting
            case .finished: finished
            case .opponentLeft: opponentLeft
            case .drawing(let grid): drawing(grid)
            case .watchingDraw: watching
            default: play
            }
            // Device-aligned glowing border while you watch the opponent draw.
            if case .watchingDraw = vm.phase {
                DeviceEdgeBorder(color: vm.opponentColor)
            }
            ZapEffectsView(controller: vm.effects)
            if vm.connectionLost {
                VStack {
                    Label("Reconnecting…", systemImage: "wifi.exclamationmark")
                        .font(.footnote.weight(.bold)).foregroundStyle(ZapTheme.ink)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(ZapTheme.wrong.opacity(0.85)))
                        .accessibilityIdentifier("duel.reconnecting")
                    Spacer()
                }.padding(.top, 6).allowsHitTesting(false)
            }
        }
    }

    /// Friends-duel screens avoid the yellow accent; Game Center's keep it.
    private var primaryTint: Color { vm.isRelay ? ZapTheme.voltPurple : ZapTheme.voltYellow }

    /// A relay duel returns to the open invite; Game Center goes back to matchmaking.
    private var newOpponentLabel: LocalizedStringKey { vm.isRelay ? "Back to Lobby" : "Find New Opponent" }

    private var connecting: some View {
        VStack(spacing: 16) {
            Image(systemName: "bolt.horizontal.circle.fill").font(.system(size: 54)).foregroundStyle(ZapTheme.voltYellow)
            Text("Connecting…").font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            ProgressView().tint(ZapTheme.voltYellow)
        }
    }

    private var play: some View {
        GeometryReader { geo in
            if PlayLayout.isWide(geo.size) { widePlay } else { stackedPlay }
        }
    }

    private var playTopBar: some View {
        HStack {
            Button { vm.leave(); onExit() } label: {
                Image(systemName: "xmark").foregroundStyle(ZapTheme.inkDim).padding(8)
            }
            Spacer()
            Text("LIVE · \(vm.roundLabel)").font(.callout.weight(.heavy)).foregroundStyle(ZapTheme.wrong)
            Spacer()
            Text("\(Int(ceil(vm.timeRemaining)))s")
                .font(.callout.weight(.heavy))
                .foregroundStyle(vm.timeRemaining <= 4 ? ZapTheme.wrong : ZapTheme.voltYellow)
        }.padding(.horizontal, 20)
    }

    private var playScores: some View {
        HStack {
            liveScore(String(localized: "You"), vm.localScore, vm.localColor, active: vm.phase == .answering)
            liveScore(vm.opponentDisplayName, vm.opponentScore, ZapTheme.inkDim,
                      active: vm.opponentAnsweredThisRound)
        }
    }

    private var waitingLabel: some View {
        Label(vm.localAnsweredCorrectly
              ? "Got it! ⚡ Waiting to see who was faster…"
              : "Waiting for \(vm.opponentDisplayName)…",
              systemImage: vm.localAnsweredCorrectly ? "bolt.fill" : "hourglass")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(vm.localAnsweredCorrectly ? ZapTheme.correct : ZapTheme.inkDim)
    }

    private var stackedPlay: some View {
        VStack(spacing: 14) {
            playTopBar
            playScores.padding(.horizontal, 18)

            Spacer()
            Text(vm.currentQuestion?.prompt ?? "")
                .font(.system(size: 23, weight: .heavy, design: .rounded))
                .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.center)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.06)))
                .padding(.horizontal, 20)
            if vm.phase == .waitingOpponent { waitingLabel }
            Spacer()
            VStack(spacing: 12) {
                ForEach(Array((vm.currentQuestion?.answers ?? []).enumerated()), id: \.offset) { i, text in
                    tile(i, text)
                }
            }.padding(.horizontal, 20).padding(.bottom, 16)
        }
    }

    /// Wide canvas: question + scores left, 2x2 answer grid right.
    private var widePlay: some View {
        let answers = Array((vm.currentQuestion?.answers ?? []).enumerated())
        return VStack(spacing: 12) {
            playTopBar
            HStack(spacing: 20) {
                VStack(spacing: 14) {
                    playScores
                    Text(vm.currentQuestion?.prompt ?? "")
                        .font(.system(size: 25, weight: .heavy, design: .rounded))
                        .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.06)))
                    if vm.phase == .waitingOpponent { waitingLabel }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 12) {
                    ForEach(Array(stride(from: 0, to: answers.count, by: 2)), id: \.self) { start in
                        HStack(spacing: 12) {
                            ForEach(answers[start..<min(start + 2, answers.count)], id: \.offset) { i, text in
                                tile(i, text, wide: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 8)
    }

    private var liveTopBar: some View {
        VStack(spacing: 14) {
            HStack {
                Button { vm.leave(); onExit() } label: {
                    Image(systemName: "xmark").foregroundStyle(ZapTheme.inkDim).padding(8)
                }
                Spacer()
                Text("LIVE · \(vm.roundLabel)").font(.callout.weight(.heavy)).foregroundStyle(ZapTheme.wrong)
                Spacer()
                Color.clear.frame(width: 28, height: 28)
            }.padding(.horizontal, 20)
            HStack {
                liveScore(String(localized: "You"), vm.localScore, vm.localColor, active: true)
                liveScore(vm.opponentDisplayName, vm.opponentScore, ZapTheme.inkDim, active: vm.opponentAnsweredThisRound)
            }.padding(.horizontal, 18)
        }
    }

    /// You won the race — press your luck.
    private func drawing(_ grid: CardGrid) -> some View {
        VStack(spacing: 16) {
            liveTopBar
            Label("You won the race!", systemImage: "bolt.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(ZapTheme.correct)
            Spacer(minLength: 0)
            CardDrawView(
                grid: grid,
                accent: vm.accentColor,
                onComplete: { slots, busted, pot in vm.completeDraw(slots: slots, busted: busted, pot: pot) },
                effects: vm.effects,
                onFlip: { slot in vm.broadcastFlip(slot) }   // let the opponent watch live
            )
            Spacer(minLength: 0)
        }
    }

    /// Opponent won the race — watch them sweat the cards live.
    private var watching: some View {
        VStack(spacing: 16) {
            liveTopBar
            Spacer(minLength: 0)
            CardSpectatorView(
                grid: vm.watchGrid,
                accent: vm.opponentColor,
                revealed: vm.liveOpponentDraw,
                busted: vm.opponentBusted,
                bannerName: vm.opponentDisplayName,
                live: true,
                effects: vm.effects
            )
            .id(vm.currentRound)   // fresh spectator state each round
            Spacer(minLength: 0)
        }
    }

    private func liveScore(_ name: String, _ score: Int, _ color: Color, active: Bool) -> some View {
        HStack {
            Circle().fill(active ? ZapTheme.correct : Color.white.opacity(0.2)).frame(width: 8, height: 8)
            Text(name).font(.subheadline.weight(.bold)).foregroundStyle(ZapTheme.ink).lineLimit(1)
            Spacer()
            Text("\(score)").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundStyle(color)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
    }

    private func tile(_ index: Int, _ text: String, wide: Bool = false) -> some View {
        let correctIndex = vm.currentQuestion?.correctIndex
        let isCorrect = vm.isRevealing && index == correctIndex
        let isWrong = vm.isRevealing && index == vm.selectedIndex && index != correctIndex
        let fill: Color = isCorrect ? ZapTheme.correct.opacity(0.85)
            : isWrong ? ZapTheme.wrong.opacity(0.85) : Color.white.opacity(0.07)
        return Button { vm.answer(index: index) } label: {
            HStack { Text(text).font(.system(size: wide ? 20 : 17, weight: .semibold, design: .rounded)).foregroundStyle(ZapTheme.ink); Spacer() }
                .padding(.horizontal, 18).padding(.vertical, 16)
                .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: 16).fill(fill))
        }
        .buttonStyle(.plain)
        .disabled(vm.phase != .answering)
    }

    private var finished: some View {
        Group {
            if let match = vm.resultMatch {
                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    MatchResultView(match: match, categoryTitle: category?.title, effects: vm.effects)
                        .id(match.id)   // re-animate each (re)match
                    rematchControls
                    Spacer(minLength: 0)
                }
            } else {
                ProgressView().tint(ZapTheme.voltYellow)
            }
        }
    }

    /// After a live match: rematch the SAME opponent instantly (reuses the
    /// connection) or go find someone else.
    private var rematchControls: some View {
        VStack(spacing: 12) {
            if vm.opponentDidLeave {
                Text("\(vm.opponentDisplayName) left").font(.footnote.weight(.semibold)).foregroundStyle(ZapTheme.inkDim)
                Button(newOpponentLabel) { onExit() }
                    .buttonStyle(ZapButtonStyle(tint: primaryTint))
            } else if vm.localWantsRematch {
                Label("Waiting for \(vm.opponentDisplayName) to accept…", systemImage: "hourglass")
                    .font(.footnote.weight(.semibold)).foregroundStyle(ZapTheme.inkDim)
                    .multilineTextAlignment(.center)
                Button("Cancel") { vm.leaveAfterMatch(); onExit() }
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
            } else if vm.opponentWantsRematch {
                Label("\(vm.opponentDisplayName) wants a rematch!", systemImage: "bolt.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ZapTheme.correct)
                    .multilineTextAlignment(.center)
                Button("Accept Rematch") { vm.requestRematch() }
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.correct))
                Button(newOpponentLabel) { vm.leaveAfterMatch(); onExit() }
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
            } else {
                Button("Rematch \(vm.opponentDisplayName)") { vm.requestRematch() }
                    .buttonStyle(ZapButtonStyle(tint: primaryTint))
                Button(newOpponentLabel) { vm.leaveAfterMatch(); onExit() }
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
            }
        }
        .padding(.horizontal, 36)
    }

    private var opponentLeft: some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.slash").font(.system(size: 48)).foregroundStyle(ZapTheme.wrong)
            Text("Opponent left").font(.title2.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("The match ended early. Your score: \(vm.localScore).")
                .foregroundStyle(ZapTheme.inkDim).multilineTextAlignment(.center)
            Button(vm.isRelay ? "Back to Lobby" : "Back to Menu", action: onExit)
                .buttonStyle(ZapButtonStyle(tint: primaryTint)).padding(.horizontal, 50)
        }.padding()
    }
}
