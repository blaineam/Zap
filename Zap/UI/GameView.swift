import SwiftUI
import SpriteKit
import ZapCore

struct GameView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    @StateObject private var vm: GameViewModel
    private let ambiance = MenuAmbianceScene(size: CGSize(width: 400, height: 860))

    init(config: GameConfig, bank: QuestionBank) {
        // Build the session synchronously from the bank RootView passes in
        // (we can't read @EnvironmentObject in init).
        _vm = StateObject(wrappedValue: GameViewModel(config: config, bank: bank))
    }

    var body: some View {
        ZStack {
            // Subtle electric ambience behind the question (drifting sparks +
            // the occasional distant bolt). The correct-answer burst is separate.
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea()
                .allowsHitTesting(false)
            content
            ZapEffectsView(controller: vm.effects)
        }
        .navigationBarBackButtonHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch vm.phase {
        case .finished:
            ResultsView(match: vm.match, category: model.bank.category(vm.config.categoryID),
                        onAgain: { restart() }, onMenu: { model.route = .menu })
        case .handoff(let nextName):
            HandoffView(nextName: nextName, color: vm.responderColor) { vm.continueAfterHandoff() }
        case .drawing(let grid):
            drawfield(grid)
        default:
            playfield
        }
    }

    /// The press-your-luck card phase, earned by a correct answer.
    private func drawfield(_ grid: CardGrid) -> some View {
        GeometryReader { geo in
            let wide = PlayLayout.isWide(geo.size)
            if wide {
                VStack(spacing: 10) {
                    topBar
                    CardDrawView(
                        grid: grid,
                        accent: categoryAccent,
                        onComplete: { slots, busted, pot in vm.completeDraw(slots: slots, busted: busted, pot: pot) },
                        effects: vm.effects,
                        wide: true,
                        sidebar: AnyView(scoreboard)
                    )
                    .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            } else {
                VStack(spacing: 18) {
                    topBar
                    scoreboard
                    Spacer(minLength: 0)
                    CardDrawView(
                        grid: grid,
                        accent: categoryAccent,
                        onComplete: { slots, busted, pot in vm.completeDraw(slots: slots, busted: busted, pot: pot) },
                        effects: vm.effects
                    )
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
    }

    private var categoryAccent: Color {
        if let hex = model.bank.category(vm.config.categoryID)?.accentHex { return Color(hex: hex) }
        return ZapTheme.voltYellow
    }

    private var playfield: some View {
        GeometryReader { geo in
            if PlayLayout.isWide(geo.size) {
                widePlayfield
            } else {
                VStack(spacing: 18) {
                    topBar
                    scoreboard
                    Spacer(minLength: 0)
                    questionCard
                    Spacer(minLength: 0)
                    answers
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
    }

    /// Wide canvas: round/timer bar across the top (the ring stays left of the
    /// Duo's trailing clock column), then the question + scores on the left and
    /// the four answers as a 2x2 grid of big buttons on the right.
    private var widePlayfield: some View {
        VStack(spacing: 12) {
            topBar
            HStack(alignment: .center, spacing: 20) {
                VStack(spacing: 14) {
                    scoreboard
                    questionCard(wide: true)
                        .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                answerGrid
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Top bar (round + timer ring + quit)

    private var topBar: some View {
        HStack {
            Button { sound.tap(); model.route = .menu } label: {
                Image(systemName: "xmark").font(.headline.weight(.bold))
                    .foregroundStyle(ZapTheme.inkDim).padding(8)
            }
            .accessibilityIdentifier("game.quit")
            Spacer()
            Text("Round \(vm.roundNumber) / \(vm.config.totalRounds)")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .accessibilityIdentifier("game.round")
            Spacer()
            timerRing
        }
    }

    private var timerRing: some View {
        let frac = vm.timeRemaining / Scoring.answerWindowSeconds
        let urgent = vm.timeRemaining <= 4
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
            Circle()
                .trim(from: 0, to: frac)
                .stroke(urgent ? ZapTheme.wrong : ZapTheme.voltYellow,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.05), value: vm.timeRemaining)
            Text("\(Int(ceil(vm.timeRemaining)))")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(urgent ? ZapTheme.wrong : ZapTheme.ink)
                .accessibilityIdentifier("game.timer")
        }
        .frame(width: 38, height: 38)
    }

    // MARK: - Scoreboard

    private var scoreboard: some View {
        HStack(spacing: 12) {
            scoreChip(slot: .one)
            if vm.config.mode == .passAndPlay { scoreChip(slot: .two) }
        }
    }

    private func scoreChip(slot: PlayerSlot) -> some View {
        let player = vm.match.player(at: slot)
        let active = vm.responderSlot == slot
        let color = Color(hex: player.colorHex)
        return HStack(spacing: 8) {
            Image(systemName: player.avatarSymbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.shownName).font(.caption.weight(.bold)).foregroundStyle(ZapTheme.ink)
                    .accessibilityIdentifier(slot == .one ? "game.name.one" : "game.name.two")
                Text("\(vm.match.score(for: slot))").font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(color)
                    .accessibilityIdentifier(slot == .one ? "game.score.one" : "game.score.two")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(active ? 0.12 : 0.05))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(color.opacity(active ? 0.8 : 0), lineWidth: 2))
        )
    }

    // MARK: - Question

    private var questionCard: some View { questionCard(wide: false) }

    private func questionCard(wide: Bool) -> some View {
        Text(vm.currentQuestion?.prompt ?? "")
            .font(.system(size: wide ? 26 : 24, weight: .heavy, design: .rounded))
            .foregroundStyle(ZapTheme.ink)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .accessibilityIdentifier("game.question")
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(ZapTheme.voltBlue.opacity(0.35), lineWidth: 1.5))
            )
    }

    // MARK: - Answers

    private var answers: some View {
        VStack(spacing: 12) {
            ForEach(Array((vm.currentQuestion?.answers ?? []).enumerated()), id: \.offset) { index, text in
                answerTile(index: index, text: text)
            }
        }
    }

    /// Wide canvas: the answers as a 2x2 grid of larger buttons.
    private var answerGrid: some View {
        let answers = Array((vm.currentQuestion?.answers ?? []).enumerated())
        return VStack(spacing: 12) {
            ForEach(Array(stride(from: 0, to: answers.count, by: 2)), id: \.self) { start in
                HStack(spacing: 12) {
                    ForEach(answers[start..<min(start + 2, answers.count)], id: \.offset) { index, text in
                        answerTile(index: index, text: text, wide: true)
                    }
                }
            }
        }
    }

    private func answerTile(index: Int, text: String, wide: Bool = false) -> some View {
        let revealing = isRevealing
        let correctIndex = vm.currentQuestion?.correctIndex
        let isCorrect = revealing && index == correctIndex
        let isWrongPick = revealing && index == vm.selectedIndex && index != correctIndex
        let fill: Color = isCorrect ? ZapTheme.correct.opacity(0.85)
            : isWrongPick ? ZapTheme.wrong.opacity(0.85)
            : Color.white.opacity(0.07)
        return Button {
            vm.answer(index: index)
        } label: {
            HStack {
                Text(text)
                    .font(.system(size: wide ? 20 : 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(ZapTheme.ink)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(wide ? 0.7 : 1)
                Spacer()
                if isCorrect { Image(systemName: "bolt.fill").foregroundStyle(.white) }
                if isWrongPick { Image(systemName: "xmark").foregroundStyle(.white) }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(fill)
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("game.answer.\(index)")
        .uiTestValue(isCorrect ? "correct" : (isWrongPick ? "wrong" : ""))
        .disabled(revealing)
        .scaleEffect(isCorrect ? 1.03 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: revealing)
    }

    private var isRevealing: Bool {
        if case .revealing = vm.phase { return true }
        return false
    }

    // MARK: - Actions

    private func restart() {
        model.route = .game(GameConfig(categoryID: vm.config.categoryID, mode: vm.config.mode,
                                       seed: GameConfig.replaySeed(after: vm.config.seed)))
    }
}

/// Pass-and-play privacy screen between turns.
struct HandoffView: View {
    let nextName: String
    let color: Color
    let onReady: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 64, weight: .bold))
                .foregroundStyle(color)
            Text("Pass to \(nextName)")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .accessibilityIdentifier("handoff.title")
            Text("No peeking! Tap when \(nextName) is ready.")
                .font(.subheadline)
                .foregroundStyle(ZapTheme.inkDim)
            Button("I'm Ready", action: onReady)
                .buttonStyle(ZapButtonStyle(tint: color))
                .accessibilityIdentifier("handoff.ready")
                .padding(.horizontal, 40)
        }
        .padding()
    }
}
