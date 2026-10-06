import SwiftUI
import ZapCore

/// The animated end-of-match scoreboard: winner crown + both players' names and
/// scores, with a lightning bolt that strikes the loser's row (red + dim +
/// shake). Shared by the app's results screen and the iMessage end-of-match
/// card. Names come from the `Match` (Game Center display names online; "You" /
/// "Challenger" in iMessage). The parent owns a full-bounds `ZapEffectsView`, so
/// pass its controller in for the strike to land correctly.
struct MatchResultView: View {
    let match: Match
    let categoryTitle: String?
    let effects: ZapEffectsController
    var compact: Bool = false

    @State private var revealed = false
    @State private var loserShake = false
    @State private var rowFrames: [PlayerSlot: CGRect] = [:]
    private let sound = SoundManager.shared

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
        VStack(spacing: compact ? 12 : 18) {
            headline
            scoreSummary
        }
        .onAppear(perform: runReveal)
    }

    private func runReveal() {
        guard !isSolo else { return }
        sound.haptic(success: true)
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

    private var headline: some View {
        VStack(spacing: 6) {
            Image(systemName: winnerSlot == nil ? "bolt.fill" : "crown.fill")
                .font(.system(size: compact ? 38 : 56, weight: .black))
                .foregroundStyle(ZapTheme.voltYellow)
                .shadow(color: ZapTheme.voltYellow.opacity(0.7), radius: compact ? 12 : 18)
                .scaleEffect(revealed && !isSolo ? 1.12 : 1)
            Text(title)
                .font(.system(size: compact ? 22 : 32, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .multilineTextAlignment(.center).minimumScaleFactor(0.6).lineLimit(2)
                .accessibilityIdentifier("results.title")
                .padding(.horizontal, 16)
            if let categoryTitle {
                Text(categoryTitle).font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.inkDim)
            }
        }
    }

    private var title: String {
        if isSolo { return String(localized: "Game Over") }
        switch match.outcome {
        case .player1Won: return String(localized: "\(match.player1.shownName) Wins!")
        case .player2Won: return String(localized: "\(match.player2.shownName) Wins!")
        case .tied: return String(localized: "It's a Tie!")
        case .inProgress: return String(localized: "Results")
        }
    }

    private var scoreSummary: some View {
        VStack(spacing: compact ? 10 : 14) {
            if isSolo {
                soloDetail
            } else {
                playerRow(slot: .one)
                playerRow(slot: .two)
            }
        }
        .padding(.horizontal, compact ? 8 : 28)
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
            Text(player.shownName)
                .font(compact ? .subheadline.weight(.bold) : .headline)
                .foregroundStyle(lost ? ZapTheme.inkDim : ZapTheme.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityIdentifier(slot == .one ? "results.name.one" : "results.name.two")
            Spacer()
            Text("\(match.score(for: slot))")
                .font(.system(size: compact ? 20 : 24, weight: .heavy, design: .rounded))
                .foregroundStyle(lost ? ZapTheme.wrong : color)
                .accessibilityIdentifier(slot == .one ? "results.score.one" : "results.score.two")
        }
        .padding(.horizontal, compact ? 14 : 18).padding(.vertical, compact ? 12 : 16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(won && revealed ? 0.14 : 0.05))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(won && revealed ? ZapTheme.voltYellow.opacity(0.9)
                                  : (lost ? ZapTheme.wrong.opacity(0.7) : .clear), lineWidth: 2))
        )
        .background(GeometryReader { g in
            Color.clear.preference(key: ResultRowFrameKey.self, value: [slot: g.frame(in: .global)])
        })
        .opacity(lost ? 0.7 : 1)
        .scaleEffect(won && revealed ? 1.04 : 1)
        .modifier(Shake(animatableData: (lost && loserShake) ? 1 : 0))
        .onPreferenceChange(ResultRowFrameKey.self) { rowFrames.merge($0) { _, new in new } }
    }

    private var soloDetail: some View {
        let correct = match.correctCount(for: .one)
        return VStack(spacing: 4) {
            Text("\(match.score(for: .one))")
                .font(.system(size: compact ? 40 : 52, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.voltYellow)
                .accessibilityIdentifier("results.soloScore")
            Text("\(correct) of \(match.totalRounds) correct")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.inkDim)
                .accessibilityIdentifier("results.correctCount")
        }
    }
}

private struct ResultRowFrameKey: PreferenceKey {
    static var defaultValue: [PlayerSlot: CGRect] = [:]
    static func reduce(value: inout [PlayerSlot: CGRect], nextValue: () -> [PlayerSlot: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
