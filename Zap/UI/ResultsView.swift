import SwiftUI
import ZapCore

struct ResultsView: View {
    @EnvironmentObject private var sound: SoundManager
    let match: Match
    let category: TriviaCategory?
    let onAgain: () -> Void
    let onMenu: () -> Void

    @State private var appear = false
    @State private var revealed = false          // winner glow + loser zap fired
    @State private var loserShake = false
    @State private var rowFrames: [PlayerSlot: CGRect] = [:]
    @StateObject private var effects = ZapEffectsController()

    // Solo = the two "players" are the same local guest. Everything else
    // (pass-and-play, realtime, online) is a versus match with two real rows.
    private var isSolo: Bool { match.player1.id == match.player2.id }
    private var winnerSlot: PlayerSlot? {
        switch match.outcome {
        case .player1Won: return .one
        case .player2Won: return .two
        default: return nil
        }
    }
    private var loserSlot: PlayerSlot? { winnerSlot?.opponent }

    var body: some View {
        ZStack {
            VStack(spacing: 22) {
                Spacer()
                headline
                scoreSummary
                Spacer()
                buttons
            }
            .scaleEffect(appear ? 1 : 0.9)
            .opacity(appear ? 1 : 0)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: appear)

            ZapEffectsView(controller: effects)
        }
        .onAppear(perform: runReveal)
    }

    private func runReveal() {
        appear = true
        sound.haptic(success: true)
        guard !isSolo else { return }
        // Beat, then strike the loser's row and light up the winner.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if let loser = loserSlot, let frame = rowFrames[loser] {
                effects.zapStrike(atGlobal: CGPoint(x: frame.midX, y: frame.midY))
                sound.play(.zap); sound.haptic(success: false)
                withAnimation(.easeInOut(duration: 0.08).repeatCount(6, autoreverses: true)) { loserShake.toggle() }
            } else {
                sound.play(.zap)
            }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { revealed = true }
        }
    }

    // MARK: - Headline

    private var headline: some View {
        VStack(spacing: 6) {
            Image(systemName: winnerSlot == nil ? "bolt.fill" : "crown.fill")
                .font(.system(size: 56, weight: .black))
                .foregroundStyle(ZapTheme.voltYellow)
                .shadow(color: ZapTheme.voltYellow.opacity(0.7), radius: 18)
                .scaleEffect(revealed && !isSolo ? 1.12 : 1)
            Text(title)
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 20)
            if let category {
                Text(category.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ZapTheme.inkDim)
            }
        }
    }

    private var title: String {
        if isSolo { return "Game Over" }
        switch match.outcome {
        case .player1Won: return "\(match.player1.displayName) Wins!"
        case .player2Won: return "\(match.player2.displayName) Wins!"
        case .tied: return "It's a Tie!"
        case .inProgress: return "Results"
        }
    }

    // MARK: - Scores

    private var scoreSummary: some View {
        VStack(spacing: 14) {
            if isSolo {
                soloDetail
            } else {
                playerRow(slot: .one)
                playerRow(slot: .two)
            }
        }
        .padding(.horizontal, 28)
    }

    private func playerRow(slot: PlayerSlot) -> some View {
        let player = match.player(at: slot)
        let color = Color(hex: player.colorHex)
        let won = winnerSlot == slot
        let lost = revealed && loserSlot == slot
        return HStack(spacing: 12) {
            Image(systemName: won ? "crown.fill" : player.avatarSymbol)
                .font(.headline)
                .foregroundStyle(won ? ZapTheme.voltYellow : (lost ? ZapTheme.wrong : color))
            Text(player.displayName)
                .font(.headline).foregroundStyle(lost ? ZapTheme.inkDim : ZapTheme.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            Text("\(match.score(for: slot))")
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundStyle(lost ? ZapTheme.wrong : color)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(won && revealed ? 0.14 : 0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(won && revealed ? ZapTheme.voltYellow.opacity(0.9)
                                      : (lost ? ZapTheme.wrong.opacity(0.7) : .clear), lineWidth: 2)
                )
        )
        // Record this row's on-screen frame so the bolt can strike the loser.
        .background(GeometryReader { g in
            Color.clear.preference(key: RowFrameKey.self, value: [slot: g.frame(in: .global)])
        })
        .opacity(lost ? 0.7 : 1)
        .scaleEffect(won && revealed ? 1.04 : 1)
        .modifier(Shake(animatableData: (lost && loserShake) ? 1 : 0))
        .onPreferenceChange(RowFrameKey.self) { rowFrames.merge($0) { _, new in new } }
    }

    private var soloDetail: some View {
        let correct = match.correctCount(for: .one)
        return VStack(spacing: 4) {
            Text("\(match.score(for: .one))")
                .font(.system(size: 52, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.voltYellow)
            Text("\(correct) of \(match.totalRounds) correct")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZapTheme.inkDim)
        }
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button("Play Again", action: { sound.tap(); onAgain() })
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow))
            Button("Main Menu", action: { sound.tap(); onMenu() })
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
        }
        .padding(.horizontal, 36)
        .padding(.bottom, 24)
    }
}

private struct RowFrameKey: PreferenceKey {
    static var defaultValue: [PlayerSlot: CGRect] = [:]
    static func reduce(value: inout [PlayerSlot: CGRect], nextValue: () -> [PlayerSlot: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
