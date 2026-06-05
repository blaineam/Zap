import SwiftUI
import SpriteKit
import ZapCore

/// The landing UI shown in the iMessage drawer. Pure SwiftUI; the controller
/// supplies the resolved state + action callbacks.
struct IMessageLandingView: View {
    enum State {
        case newChallenge
        case watchOpponent(Match, PlayerSlot, PlayerSlot)  // (match, yourSlot, oppSlot) — replay their draw
        case takeTurn(Match, PlayerSlot)
        case sendTurn(Match)       // played but not yet sent (or composed msg deleted)
        case waiting(Match)
        case complete(Match)
    }

    let state: State
    let categories: [TriviaCategory]
    let onCreate: (String) -> Void
    let onTakeTurn: (Match, PlayerSlot) -> Void
    let onSendTurn: (Match) -> Void
    let onRematch: (Match) -> Void

    private let ambiance = MenuAmbianceScene(size: CGSize(width: 360, height: 760))
    @StateObject private var effects = ZapEffectsController()

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea().allowsHitTesting(false)
            switch state {
            case .newChallenge: newChallenge
            case .watchOpponent(let m, let you, let opp): watchOpponent(m, you, opp)
            case .takeTurn(let m, let slot): takeTurn(m, slot)
            case .sendTurn(let m): sendTurn(m)
            case .waiting(let m): waiting(m)
            case .complete(let m): complete(m)
            }
            ZapEffectsView(controller: effects)
        }
    }

    /// Replay the opponent's winning draw before you take your turn.
    private func watchOpponent(_ match: Match, _ you: PlayerSlot, _ opp: PlayerSlot) -> some View {
        let last = match.answersByPlayer[opp]?.last
        let seed = last?.drawSeed ?? match.gridSeed(round: 0)
        let slots = last?.drawnSlots ?? []
        let busted = last?.drawOutcome?.busted ?? false
        let oppColor = Color(hex: match.player(at: opp).colorHex)
        return VStack(spacing: 14) {
            header
            CardSpectatorView(grid: CardGrid(seed: seed), accent: oppColor,
                              revealed: slots, busted: busted,
                              bannerName: match.player(at: opp).displayName, live: false, effects: effects)
            Button("Play My Turn") { onTakeTurn(match, you) }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow)).padding(.horizontal, 30)
        }.padding(.vertical, 12)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill").foregroundStyle(ZapTheme.voltYellow)
            Text("ZAP").font(.system(size: 18, weight: .black, design: .rounded)).tracking(3).foregroundStyle(ZapTheme.ink)
        }
    }

    private var newChallenge: some View {
        VStack(spacing: 12) {
            header
            Text("Challenge a friend").font(.headline).foregroundStyle(ZapTheme.ink)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(categories) { cat in
                        let accent = Color(hex: cat.accentHex)
                        Button { onCreate(cat.id) } label: {
                            HStack {
                                Image(systemName: cat.symbol).foregroundStyle(accent)
                                Text(cat.title).font(.caption.weight(.bold)).foregroundStyle(ZapTheme.ink).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.5), lineWidth: 1)))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 14)
            }
        }.padding(.vertical, 12)
    }

    private func takeTurn(_ match: Match, _ slot: PlayerSlot) -> some View {
        let qNum = min(match.answersGiven(by: slot) + 1, match.totalRounds)
        return VStack(spacing: 14) {
            header
            Text("Your turn!").font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("Question \(qNum) of \(match.totalRounds)  ·  You \(match.score(for: slot)) – \(match.score(for: slot.opponent)) \(match.player(at: slot.opponent).displayName)")
                .font(.subheadline).foregroundStyle(ZapTheme.inkDim).multilineTextAlignment(.center)
            Button("Answer Question \(qNum)") { onTakeTurn(match, slot) }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow)).padding(.horizontal, 30)
        }.padding()
    }

    /// Your turn is played but the bubble hasn't been sent (e.g. you deleted the
    /// composed message). Offer to send it again — never to replay the turn.
    private func sendTurn(_ match: Match) -> some View {
        VStack(spacing: 12) {
            header
            Image(systemName: "paperplane.circle.fill").font(.system(size: 50)).foregroundStyle(ZapTheme.voltYellow)
            Text(match.isComplete ? "Send the final result" : "Send your turn")
                .font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("Your answer is ready — tap to send it to your friend.")
                .font(.subheadline).foregroundStyle(ZapTheme.inkDim).multilineTextAlignment(.center)
            Button(match.isComplete ? "Send Result" : "Send My Turn") { onSendTurn(match) }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow)).padding(.horizontal, 30)
        }.padding()
    }

    private func waiting(_ match: Match) -> some View {
        VStack(spacing: 12) {
            header
            Image(systemName: "paperplane.fill").font(.largeTitle).foregroundStyle(ZapTheme.voltBlue)
            Text("Turn sent!").font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("Waiting for your friend to answer.").font(.subheadline).foregroundStyle(ZapTheme.inkDim)
        }.padding()
    }

    private func complete(_ match: Match) -> some View {
        let winner: String = {
            switch match.outcome {
            case .player1Won: return "\(match.player1.displayName) wins!"
            case .player2Won: return "\(match.player2.displayName) wins!"
            default: return "It's a tie!"
            }
        }()
        return VStack(spacing: 12) {
            header
            Image(systemName: "crown.fill").font(.largeTitle).foregroundStyle(ZapTheme.voltYellow)
            Text(winner).font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
            Text("\(match.score(for: .one)) – \(match.score(for: .two))").font(.headline).foregroundStyle(ZapTheme.inkDim)
            Button("Rematch") { onRematch(match) }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltPurple)).padding(.horizontal, 40)
        }.padding()
    }
}
