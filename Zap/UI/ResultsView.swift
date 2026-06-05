import SwiftUI
import ZapCore

struct ResultsView: View {
    @EnvironmentObject private var sound: SoundManager
    let match: Match
    let category: TriviaCategory?
    let onAgain: () -> Void
    let onMenu: () -> Void

    @State private var appear = false

    private var isPassAndPlay: Bool { match.player2.id == Player.localChallenger.id }

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            headline
            scoreSummary
            Spacer()
            VStack(spacing: 12) {
                Button("Play Again", action: { sound.tap(); onAgain() })
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow))
                Button("Main Menu", action: { sound.tap(); onMenu() })
                    .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 24)
        }
        .scaleEffect(appear ? 1 : 0.9)
        .opacity(appear ? 1 : 0)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: appear)
        .onAppear { appear = true; sound.haptic(success: true) }
    }

    private var headline: some View {
        VStack(spacing: 6) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 56, weight: .black))
                .foregroundStyle(ZapTheme.voltYellow)
                .shadow(color: ZapTheme.voltYellow.opacity(0.7), radius: 18)
            Text(title)
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
            if let category {
                Text(category.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ZapTheme.inkDim)
            }
        }
    }

    private var title: String {
        if isPassAndPlay {
            switch match.outcome {
            case .player1Won: return "\(match.player1.displayName) Wins!"
            case .player2Won: return "\(match.player2.displayName) Wins!"
            case .tied: return "It's a Tie!"
            case .inProgress: return "Results"
            }
        } else {
            return "Zapped!"
        }
    }

    private var scoreSummary: some View {
        VStack(spacing: 14) {
            if isPassAndPlay {
                playerRow(slot: .one)
                playerRow(slot: .two)
            } else {
                soloDetail
            }
        }
        .padding(.horizontal, 28)
    }

    private func playerRow(slot: PlayerSlot) -> some View {
        let player = match.player(at: slot)
        let color = Color(hex: player.colorHex)
        let won = (slot == .one && match.outcome == .player1Won) || (slot == .two && match.outcome == .player2Won)
        return HStack {
            Image(systemName: won ? "crown.fill" : player.avatarSymbol)
                .foregroundStyle(won ? ZapTheme.voltYellow : color)
            Text(player.displayName).font(.headline).foregroundStyle(ZapTheme.ink)
            Spacer()
            Text("\(match.score(for: slot))")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(won ? 0.12 : 0.05)))
    }

    private var soloDetail: some View {
        let correct = match.correctCount(for: .one)
        return VStack(spacing: 4) {
            Text("\(match.score(for: .one))")
                .font(.system(size: 48, weight: .black, design: .rounded))
                .foregroundStyle(ZapTheme.voltYellow)
            Text("\(correct) of \(match.totalRounds) correct")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZapTheme.inkDim)
        }
    }
}
