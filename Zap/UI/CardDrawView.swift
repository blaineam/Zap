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
    var headline: LocalizedStringKey = "Press your luck"
    /// Fired the moment a card is flipped (slot index) — lets a live match
    /// broadcast each pick so the opponent can watch in real time.
    var onFlip: ((Int) -> Void)? = nil
    /// Wide landscape canvas: headline, pot and Lock on the left, the 3x3 grid
    /// on the right, sized to the height it is given. Stacked (false) is the
    /// original phone layout, untouched.
    var wide = false
    /// Extra content above the headline in the wide left column (the scoreboard).
    var sidebar: AnyView? = nil

    init(grid: CardGrid, accent: Color,
         onComplete: @escaping (_ slots: [Int], _ busted: Bool, _ pot: Int) -> Void,
         effects: ZapEffectsController? = nil, headline: LocalizedStringKey = "Press your luck",
         onFlip: ((Int) -> Void)? = nil, wide: Bool = false, sidebar: AnyView? = nil,
         preview: [Int]? = nil) {
        self.wide = wide; self.sidebar = sidebar
        self.grid = grid; self.accent = accent; self.onComplete = onComplete
        self.effects = effects; self.headline = headline; self.onFlip = onFlip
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

    /// The dramatic pause on "ZAPPED!" before the bust is reported. UI tests
    /// that assert the bust state stretch it (DEBUG-only, `-UITestRevealSeconds`).
    private static var bustBeat: TimeInterval {
        #if DEBUG
        if let seconds = UITestMode.revealSeconds { return seconds }
        #endif
        return 1.1
    }
    private var safeRemaining: Int { CardGrid.safeCount - order.filter { !grid.card(at: $0).isZap }.count }

    @ViewBuilder var body: some View {
        if wide {
            wideBody
        } else {
            VStack(spacing: 16) {
                header
                gridView
                    .modifier(Shake(animatableData: shake ? 1 : 0))
                controls
            }
            .padding(.horizontal, 20)
        }
    }

    private var wideBody: some View {
        GeometryReader { geo in
            // Three rows of cards fill the height; cap so they stay card-shaped.
            let rowHeight = min(170, max(70, (geo.size.height - 2 * 12) / 3))
            HStack(spacing: 28) {
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    sidebar
                    header
                    controls
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: 300)
                gridView(cardHeight: rowHeight)
                    .modifier(Shake(animatableData: shake ? 1 : 0))
                    .frame(maxWidth: 620)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(busted ? "ZAPPED!" : headline)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(busted ? ZapTheme.wrong : ZapTheme.ink)
                .accessibilityIdentifier("draw.headline")
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(ZapTheme.voltYellow)
                Text("Round pot")
                    .font(.caption.weight(.bold)).foregroundStyle(ZapTheme.inkDim)
                Text("\(pot)")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(busted ? ZapTheme.wrong : ZapTheme.voltYellow)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("draw.pot")
            }
        }
    }

    private var gridView: some View { gridView(cardHeight: 92) }

    private func gridView(cardHeight: CGFloat) -> some View {
        ZStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(0..<CardGrid.size, id: \.self) { slot in
                    cardCell(slot, height: cardHeight)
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

    private func cardCell(_ slot: Int, height: CGFloat) -> some View {
        let isUp = revealed.contains(slot)
        let card = grid.card(at: slot)
        return FlipCard(card: card, accent: accent, isUp: isUp)
        .frame(height: height)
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
        .uiTestElement("draw.card.\(slot)")
        .uiTestValue(isUp ? (card.isZap ? "zap" : "+\(card.value)") : "hidden")
        .disabled(isUp || locked)
        .allowsHitTesting(!isUp && !locked)
    }

    /// No more flips once the round is over OR a Zap has busted it (the bust
    /// has a ~1s dramatic beat before `done`; input must lock immediately).
    private var locked: Bool { done || busted }

    private var controls: some View {
        HStack(spacing: 14) {
            if !locked {
                Button {
                    sound.tap()
                    finish(busted: false)
                } label: {
                    Label(order.isEmpty ? "Skip" : "Lock \(pot)", systemImage: "lock.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ZapButtonStyle(tint: order.isEmpty ? ZapTheme.voltBlue : ZapTheme.correct))
                .accessibilityIdentifier("draw.lock")
                .disabled(false)
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 10)
    }

    // MARK: - Flip logic

    private func flip(_ slot: Int) {
        // Once busted (or finished), the round is over — ignore any further taps,
        // even rapid ones queued before the Zap's reveal animation settles.
        guard !revealed.contains(slot), !locked else { return }
        let card = grid.card(at: slot)
        sound.play(.click); sound.tap()
        onFlip?(slot)   // broadcast the pick so a live opponent can watch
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
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.bustBeat) { finish(busted: true) }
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

