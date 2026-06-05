import SwiftUI
import SpriteKit
import ZapCore

/// Plays one player's turn inside the iMessage bubble: answer one question, then
/// hand the updated match back via `onComplete`. Styled to match the main app —
/// ambient electric field, procedural lightning + sparks on each answer, the
/// original SFX, and glossy answer tiles.
@MainActor
final class InMessageTurnModel: ObservableObject {
    enum Phase: Equatable { case answering, revealing(Bool), done }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var selectedIndex: Int?

    let questions: [Question]
    let localSlot: PlayerSlot
    let effects = ZapEffectsController()
    private let sound = SoundManager.shared
    private let onComplete: (Match) -> Void
    private var start = Date()

    init(match: Match, bank: QuestionBank, localSlot: PlayerSlot, onComplete: @escaping (Match) -> Void) {
        self.match = match
        self.localSlot = localSlot
        self.onComplete = onComplete
        self.questions = bank.matchQuestions(categoryID: match.categoryID, seed: match.rangeSeed, count: match.totalRounds)
        if match.answersGiven(by: localSlot) >= match.totalRounds { phase = .done }
        start = Date()
    }

    var round: Int { match.answersGiven(by: localSlot) }
    var currentQuestion: Question? { round < questions.count ? questions[round] : nil }
    var localScore: Int { match.score(for: localSlot) }
    var accent: Color { Color(hex: match.player(at: localSlot).colorHex) }

    /// Answer THIS one question, then hand the match back — one question per
    /// bubble. Fires the same juice the main app uses.
    func answer(_ index: Int) {
        guard case .answering = phase, let q = currentQuestion else { return }
        selectedIndex = index
        let elapsed = Date().timeIntervalSince(start)
        let correct = index == q.correctIndex
        let pts = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: elapsed)
        let recorded = AnsweredQuestion(questionID: q.id, roundIndex: round, chosenIndex: index,
                                        correct: correct, secondsTaken: elapsed, pointsAwarded: pts)

        // Compute the advanced match now and LOCK it immediately via the
        // anti-tamper bridge. This is the moment the turn is committed — if the
        // player re-opens the extension before sending the bubble, the lock
        // prevents re-answering (and re-rolling a wrong answer). The DISPLAY
        // advances only after the reveal so the tiles don't flip mid-animation.
        var advanced = match
        advanced.recordAnswer(recorded, by: localSlot)
        IMessageMatchBridge.recordMatchProgress(advanced)

        if correct {
            sound.play(.correct); sound.haptic(success: true); effects.correct(color: accent)
        } else {
            sound.play(.wrong); sound.haptic(success: false); effects.wrong()
        }
        phase = .revealing(correct)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self else { return }
            self.match = advanced
            self.phase = .done
            self.onComplete(advanced)
        }
    }
}

struct InMessageTriviaView: View {
    @StateObject private var model: InMessageTurnModel
    private let ambiance = MenuAmbianceScene(size: CGSize(width: 360, height: 760))

    init(match: Match, bank: QuestionBank, localSlot: PlayerSlot, onComplete: @escaping (Match) -> Void) {
        _model = StateObject(wrappedValue: InMessageTurnModel(match: match, bank: bank, localSlot: localSlot, onComplete: onComplete))
    }

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 12) {
                header
                Spacer(minLength: 0)
                questionCard
                Spacer(minLength: 0)
                tiles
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
