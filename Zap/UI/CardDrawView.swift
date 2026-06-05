import SwiftUI
import ZapCore

/// The press-your-luck card phase: a shared 3×3 grid of face-down cards (1/2/3
/// points, two Zaps). Tap to flip — each card does a 3D flip and grows to
/// present what you drew, then its points fly into your round pot. Keep flipping
/// to grow the pot or **Lock** to bank it; a Zap busts the round (and calls down
/// the lightning). Reports the final outcome via `onComplete`.
///
/// Self-contained so Solo, Pass-and-Play, iMessage, and realtime all share the
/// identical look + feel from one `CardGrid`.
struct CardDrawView: View {
    let grid: CardGrid
    let accent: Color
    /// slots flipped (in order), whether the round busted, and the banked pot.
    let onComplete: (_ slots: [Int], _ busted: Bool, _ pot: Int) -> Void
    var effects: ZapEffectsController? = nil
    var headline: String = "Press your luck"

    init(grid: CardGrid, accent: Color,
         onComplete: @escaping (_ slots: [Int], _ busted: Bool, _ pot: Int) -> Void,
         effects: ZapEffectsController? = nil, headline: String = "Press your luck",
         preview: [Int]? = nil) {
        self.grid = grid; self.accent = accent; self.onComplete = onComplete
        self.effects = effects; self.headline = headline
        // Screenshot/preview: start with some safe cards already flipped.
        if let preview {
            let safe = preview.filter { !grid.card(at: $0).isZap }
            _order = State(initialValue: safe)
            _revealed = State(initialValue: Set(safe))
            _pot = State(initialValue: safe.reduce(0) { $0 + grid.card(at: $1).value })
        }
    }

    @State private var order: [Int] = []        // slots flipped, in order
    @State private var revealed: Set<Int> = []
    @State private var pot = 0
    @State private var grew: Int? = nil          // card currently doing the grow-pop
    @State private var busted = false
    @State private var done = false
    @State private var shake = false
    @State private var floaters: [Floater] = []  // rising "+N" chips
    @State private var floaterSeq = 0
    @State private var cardFrames: [Int: CGRect] = [:]  // global frames for the strike target
    @State private var zapSlot: Int? = nil
    @State private var zapFlash = false

    private let sound = SoundManager.shared
    private var safeRemaining: Int { CardGrid.safeCount - order.filter { !grid.card(at: $0).isZap }.count }

    var body: some View {
        VStack(spacing: 16) {
            header
            gridView
                .modifier(Shake(animatableData: shake ? 1 : 0))
            controls
        }
        .padding(.horizontal, 20)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(busted ? "ZAPPED!" : headline)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(busted ? ZapTheme.wrong : ZapTheme.ink)
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(ZapTheme.voltYellow)
                Text("Round pot")
                    .font(.caption.weight(.bold)).foregroundStyle(ZapTheme.inkDim)
                Text("\(pot)")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(busted ? ZapTheme.wrong : ZapTheme.voltYellow)
                    .contentTransition(.numericText())
            }
        }
    }

    private var gridView: some View {
        ZStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(0..<CardGrid.size, id: \.self) { slot in
                    cardCell(slot)
                }
            }
            // Rising "+N" point chips.
            ForEach(floaters) { f in
                Text("+\(f.value)")
                    .font(.system(size: 28, weight: .black, design: .rounded))
                    .foregroundStyle(ZapTheme.voltYellow)
                    .shadow(color: ZapTheme.voltYellow.opacity(0.7), radius: 8)
                    .offset(f.offset)
                    .opacity(f.opacity)
            }
        }
        .onPreferenceChange(CardFrameKey.self) { cardFrames = $0 }
    }

    private func cardCell(_ slot: Int) -> some View {
        let isUp = revealed.contains(slot)
        let card = grid.card(at: slot)
        return ZStack {
            cardBack.opacity(isUp ? 0 : 1)
            cardFace(card).opacity(isUp ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)) // pre-flip so it reads after parent rotates
        }
        .frame(height: 92)
        .rotation3DEffect(.degrees(isUp ? 180 : 0), axis: (x: 0, y: 1, z: 0))
        .scaleEffect(grew == slot ? 1.18 : (isUp ? 0.96 : 1))
        .opacity(isUp && grew != slot ? 0.82 : 1)
        // Capture the cell's on-screen frame so the bolt can land on it.
        .background(GeometryReader { g in
            Color.clear.preference(key: CardFrameKey.self, value: [slot: g.frame(in: .global)])
        })
        // White impact flash on the card that got Zapped.
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white)
                .opacity(zapSlot == slot && zapFlash ? 0.85 : 0)
                .allowsHitTesting(false)
        )
        .onTapGesture { flip(slot) }
        .disabled(isUp || done)
        .allowsHitTesting(!isUp && !done)
    }

    private var cardBack: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "1B2240"), Color(hex: "10142B")],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "bolt.fill")
                    .font(.system(size: 30, weight: .black))
                    .foregroundStyle(accent.opacity(0.30))
            )
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(accent.opacity(0.55), lineWidth: 1.5))
    }

    @ViewBuilder private func cardFace(_ card: Card) -> some View {
        if card.isZap {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [ZapTheme.wrong.opacity(0.9), Color(hex: "7A0E12")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    VStack(spacing: 2) {
                        Image(systemName: "bolt.trianglebadge.exclamationmark.fill")
                            .font(.system(size: 26, weight: .black)).foregroundStyle(.white)
                        Text("ZAP!").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white)
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.4), lineWidth: 1.5))
        } else {
            let c = valueColor(card.value)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [c.opacity(0.32), c.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                .overlay(
                    VStack(spacing: 0) {
                        Text("\(card.value)").font(.system(size: 38, weight: .black, design: .rounded)).foregroundStyle(c)
                        Text(card.value == 1 ? "point" : "points").font(.system(size: 10, weight: .bold)).foregroundStyle(ZapTheme.inkDim)
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(c.opacity(0.7), lineWidth: 1.5))
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            if !done {
                Button {
                    sound.tap()
                    finish(busted: false)
                } label: {
                    Label(order.isEmpty ? "Skip" : "Lock \(pot)", systemImage: "lock.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ZapButtonStyle(tint: order.isEmpty ? ZapTheme.voltBlue : ZapTheme.correct))
                .disabled(false)
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 10)
    }

    // MARK: - Flip logic

    private func flip(_ slot: Int) {
        guard !revealed.contains(slot), !done else { return }
        let card = grid.card(at: slot)
        sound.play(.click); sound.tap()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
            revealed.insert(slot)
            order.append(slot)
            grew = slot
        }
        // settle the grow-pop
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { grew = nil }
        }

        if card.isZap {
            zapHit(slot)
        } else {
            sound.play(.correct); sound.haptic(success: true)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { pot += card.value }
            spawnFloater(value: card.value)
            // Cleared the whole board (all safe cards) → auto-bank.
            if safeRemaining == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { finish(busted: false) }
            }
        }
    }

    private func zapHit(_ slot: Int) {
        busted = true
        sound.play(.zap); sound.haptic(success: false)
        // Land the bolt directly ON the Zap card (its on-screen position),
        // not just a generic strike behind the grid.
        if let frame = cardFrames[slot] {
            effects?.zapStrike(atGlobal: CGPoint(x: frame.midX, y: frame.midY))
        } else {
            effects?.zap(color: ZapTheme.voltYellow)
        }
        // White impact flash on the struck card.
        zapSlot = slot
        zapFlash = true
        withAnimation(.easeOut(duration: 0.5)) { zapFlash = false }
        withAnimation(.default) { pot = 0 }
        withAnimation(.easeInOut(duration: 0.08).repeatCount(5, autoreverses: true)) { shake.toggle() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { finish(busted: true) }
    }

    private func finish(busted: Bool) {
        guard !done else { return }
        done = true
        onComplete(order, busted, busted ? 0 : pot)
    }

    private func spawnFloater(value: Int) {
        floaterSeq += 1
        let f = Floater(id: floaterSeq, value: value)
        floaters.append(f)
        if let i = floaters.firstIndex(where: { $0.id == f.id }) {
            withAnimation(.easeOut(duration: 0.9)) {
                floaters[i].offset = CGSize(width: 0, height: -120)
                floaters[i].opacity = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
            floaters.removeAll { $0.id == f.id }
        }
    }

    private func valueColor(_ v: Int) -> Color {
        switch v {
        case 1: return ZapTheme.voltBlue
        case 2: return ZapTheme.voltYellow
        default: return Color(hex: "FF9F0A")
        }
    }

    private struct Floater: Identifiable {
        let id: Int
        let value: Int
        var offset: CGSize = .zero
        var opacity: Double = 1
    }
}

/// Collects each card cell's on-screen (global) frame so the lightning can
/// strike the exact card that was drawn.
private struct CardFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// A quick horizontal shake for the Zap bust.
private struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(animatableData * .pi * 8) * 9, y: 0))
    }
}
