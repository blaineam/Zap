import SwiftUI
import SpriteKit
import ZapCore

#if ZAP_TESTS_HOST
@testable import Zap
#endif

/// Plays one player's turn inside the iMessage bubble: answer one question, then
/// hand the updated match back via `onComplete`. Styled to match the main app —
/// ambient electric field, procedural lightning + sparks on each answer, the
/// original SFX, and glossy answer tiles.
@MainActor
final class InMessageTurnModel: ObservableObject {
    enum Phase: Equatable { case answering, revealing(Bool), drawing(CardGrid), done }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var selectedIndex: Int?

    let questions: [Question]
    let localSlot: PlayerSlot
    let effects = ZapEffectsController()
    private let sound = SoundManager.shared
    private let onComplete: (Match) -> Void
    private var start = Date()
    private var pending: (question: Question, chosen: Int, correct: Bool, seconds: Double, round: Int)?

    /// Screenshot stub only: slots shown already flipped when the model opens
    /// straight into the draw phase.
    let previewSlots: [Int]?

    init(match: Match, bank: QuestionBank, localSlot: PlayerSlot, screenshotDraw: Bool = false,
         onComplete: @escaping (Match) -> Void) {
        self.match = match
        self.localSlot = localSlot
        self.onComplete = onComplete
        self.questions = bank.matchQuestions(categoryID: match.categoryID, seed: match.rangeSeed, count: match.totalRounds)
        let stubGrid = screenshotDraw
            ? CardGrid(seed: match.gridSeed(round: match.answersGiven(by: localSlot))) : nil
        previewSlots = stubGrid.map { grid in
            Array((0..<CardGrid.size).filter { !grid.card(at: $0).isZap }.prefix(2))
        }
        if let stubGrid { phase = .drawing(stubGrid) }
        if match.answersGiven(by: localSlot) >= match.totalRounds { phase = .done }
        start = Date()
    }

    var round: Int { match.answersGiven(by: localSlot) }
    var currentQuestion: Question? { round < questions.count ? questions[round] : nil }
    var localScore: Int { match.score(for: localSlot) }
    var accent: Color { Color(hex: match.player(at: localSlot).colorHex) }
    var gridSeed: UInt64 { match.gridSeed(round: round) }

    /// Answer THIS one question. A correct answer earns a press-your-luck draw;
    /// a wrong answer ends the turn with no points. No lightning for a correct
    /// answer — that's saved for drawing a Zap.
    func answer(_ index: Int) {
        guard case .answering = phase, let q = currentQuestion else { return }
        selectedIndex = index
        let elapsed = Date().timeIntervalSince(start)
        let correct = index == q.correctIndex
        pending = (q, index, correct, elapsed, round)

        if correct {
            sound.play(.correct); sound.haptic(success: true)
        } else {
            sound.play(.wrong); sound.haptic(success: false); effects.wrong()
        }
        phase = .revealing(correct)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self else { return }
            if correct {
                self.phase = .drawing(CardGrid(seed: self.gridSeed))
            } else {
                self.commit(pointsAwarded: 0, drawSeed: nil, slots: [])
            }
        }
    }

    /// Called by `CardDrawView` when the player locks or busts.
    func completeDraw(slots: [Int], busted: Bool, pot: Int) {
        guard case .drawing(let grid) = phase else { return }
        commit(pointsAwarded: pot, drawSeed: grid.seed, slots: slots)
    }

    private func commit(pointsAwarded: Int, drawSeed: UInt64?, slots: [Int]) {
        guard let p = pending else { return }
        pending = nil
        let recorded = AnsweredQuestion(questionID: p.question.id, roundIndex: p.round, chosenIndex: p.chosen,
                                        correct: p.correct, secondsTaken: p.seconds, pointsAwarded: pointsAwarded,
                                        drawSeed: drawSeed, drawnSlots: slots)
        var advanced = match
        advanced.recordAnswer(recorded, by: localSlot)
        // Commit + lock the turn now (anti-tamper) — this is the point of no
        // re-answering / re-drawing for the round.
        IMessageMatchBridge.recordMatchProgress(advanced)
        match = advanced
        phase = .done
        onComplete(advanced)
    }
}

struct InMessageTriviaView: View {
    @StateObject private var model: InMessageTurnModel
    private let ambiance = MenuAmbianceScene(size: CGSize(width: 360, height: 760))

    init(match: Match, bank: QuestionBank, localSlot: PlayerSlot, screenshotDraw: Bool = false,
         onComplete: @escaping (Match) -> Void) {
        _model = StateObject(wrappedValue: InMessageTurnModel(match: match, bank: bank, localSlot: localSlot,
                                                              screenshotDraw: screenshotDraw, onComplete: onComplete))
    }

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 12) {
                header
                Spacer(minLength: 0)
                if case .drawing(let grid) = model.phase {
                    CardDrawView(
                        grid: grid,
                        accent: model.accent,
                        onComplete: { slots, busted, pot in model.completeDraw(slots: slots, busted: busted, pot: pot) },
                        effects: model.effects,
                        headline: "Press your luck",
                        preview: model.previewSlots
                    )
                } else {
                    questionCard
                    Spacer(minLength: 0)
                    tiles
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)

            ZapEffectsView(controller: model.effects)
        }
    }

    private var header: some View {
        HStack {
            Label("Question \(min(model.round + 1, model.match.totalRounds))/\(model.match.totalRounds)",
                  systemImage: "bolt.fill")
                .font(.caption.weight(.bold)).foregroundStyle(ZapTheme.voltYellow)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(model.accent)
                Text("\(model.localScore)").font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(model.accent)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .padding(.top, 6)
    }

    private var questionCard: some View {
        Text(model.currentQuestion?.prompt ?? "")
            .font(.system(size: 19, weight: .heavy, design: .rounded))
            .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(ZapTheme.voltBlue.opacity(0.35), lineWidth: 1.5))
            )
    }

    private var tiles: some View {
        VStack(spacing: 10) {
            ForEach(Array((model.currentQuestion?.answers ?? []).enumerated()), id: \.offset) { i, text in
                tile(i, text)
            }
        }
        .padding(.bottom, 6)
    }

    private func tile(_ index: Int, _ text: String) -> some View {
        let revealing: Bool = { if case .revealing = model.phase { return true }; return false }()
        let correctIndex = model.currentQuestion?.correctIndex
        let isCorrect = revealing && index == correctIndex
        let isWrong = revealing && index == model.selectedIndex && index != correctIndex
        let fill: Color = isCorrect ? ZapTheme.correct : isWrong ? ZapTheme.wrong : Color.white.opacity(0.07)
        return Button { model.answer(index) } label: {
            HStack(spacing: 8) {
                Text(text).font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if isCorrect { Image(systemName: "bolt.fill").foregroundStyle(.white) }
                if isWrong { Image(systemName: "xmark").foregroundStyle(.white) }
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isCorrect || isWrong
                              ? AnyShapeStyle(LinearGradient(colors: [fill.adjusted(brightness: 1.15), fill.adjusted(brightness: 0.85)],
                                                             startPoint: .top, endPoint: .bottom))
                              : AnyShapeStyle(fill))
                    RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }
                .shadow(color: (isCorrect ? ZapTheme.correct : isWrong ? ZapTheme.wrong : .clear).opacity(0.5),
                        radius: (isCorrect || isWrong) ? 10 : 0)
            )
            .scaleEffect(isCorrect ? 1.03 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: revealing)
        }
        .buttonStyle(.plain)
        .disabled(revealing)
    }
}
