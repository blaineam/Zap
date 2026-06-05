import SwiftUI
import ZapCore

/// A non-interactive view of someone ELSE's press-your-luck draw. Driven purely
/// by `revealed` (the ordered slots they've flipped) — feed slots one at a time
/// on a timer for a turn-based replay, or append them as live `.flip` messages
/// arrive in a realtime match. A banner + accent border make clear it's the
/// opponent's winning selection, not yours.
struct CardSpectatorView: View {
    let grid: CardGrid
    let accent: Color
    let revealed: [Int]       // ordered slots the opponent has flipped so far
    let busted: Bool          // their run ended on a Zap
    let bannerName: String    // e.g. "Challenger"
    var live: Bool = false    // true = watching live, false = replay
    var effects: ZapEffectsController? = nil

    @State private var shown: [Int] = []
    @State private var pot = 0
    @State private var grew: Int? = nil
    @State private var zapSlot: Int? = nil
    @State private var zapFlash = false
    @State private var shake = false
    @State private var cardFrames: [Int: CGRect] = [:]
    private let sound = SoundManager.shared

    var body: some View {
        VStack(spacing: 14) {
            banner
            header
            gridView.modifier(Shake(animatableData: shake ? 1 : 0))
        }
        .padding(.horizontal, 20)
        .onAppear { sync() }
        .onChange(of: revealed) { _, _ in sync() }
    }

    private var banner: some View {
        HStack(spacing: 7) {
            Image(systemName: live ? "dot.radiowaves.left.and.right" : "play.circle.fill")
                .foregroundStyle(accent)
            Text(live ? "\(bannerName) is drawing…" : "\(bannerName)'s turn")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Capsule().fill(accent.opacity(0.18)).overlay(Capsule().strokeBorder(accent.opacity(0.7), lineWidth: 1.5)))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill").font(.caption).foregroundStyle(ZapTheme.voltYellow)
            Text("Their pot").font(.caption.weight(.bold)).foregroundStyle(ZapTheme.inkDim)
            Text("\(pot)")
                .font(.system(size: 24, weight: .black, design: .rounded))
                .foregroundStyle(busted && doneShowing ? ZapTheme.wrong : ZapTheme.voltYellow)
                .contentTransition(.numericText())
        }
    }

    private var gridView: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(0..<CardGrid.size, id: \.self) { slot in
                let isUp = shown.contains(slot)
                FlipCard(card: grid.card(at: slot), accent: accent, isUp: isUp)
                    .frame(height: 92)
                    .scaleEffect(grew == slot ? 1.18 : (isUp ? 0.96 : 1))
                    .opacity(isUp && grew != slot ? 0.82 : 1)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: SpectatorFrameKey.self, value: [slot: g.frame(in: .global)])
                    })
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.white).opacity(zapSlot == slot && zapFlash ? 0.85 : 0)
                    )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(0.5), lineWidth: 2)   // border = "their selection"
        )
        .onPreferenceChange(SpectatorFrameKey.self) { cardFrames = $0 }
    }

    private var doneShowing: Bool { shown.count >= revealed.count && !revealed.isEmpty }

    // Reveal any slots in `revealed` we haven't animated yet, in order.
    private func sync() {
        let pending = revealed.filter { !shown.contains($0) }
        for (i, slot) in pending.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.4) { revealOne(slot) }
        }
    }

    private func revealOne(_ slot: Int) {
        guard !shown.contains(slot) else { return }
        let card = grid.card(at: slot)
        sound.play(.click)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { shown.append(slot); grew = slot }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { grew = nil }
        }
        if card.isZap {
            zapSlot = slot; zapFlash = true
            sound.play(.zap); sound.haptic(success: false)
            if let f = cardFrames[slot] { effects?.zapStrike(atGlobal: CGPoint(x: f.midX, y: f.midY)) }
            else { effects?.zap(color: ZapTheme.voltYellow) }
            withAnimation(.easeOut(duration: 0.5)) { zapFlash = false }
            withAnimation(.easeInOut(duration: 0.08).repeatCount(5, autoreverses: true)) { shake.toggle() }
        } else {
            sound.play(.correct)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { pot += card.value }
        }
    }
}

private struct SpectatorFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
