import SwiftUI
import ZapCore

/// Plays one player's full turn inside the iMessage bubble: answer all of the
/// local slot's rounds, then hand the updated match back via `onComplete`. Uses
/// ZapCore's bundled question bank so both participants draw the same seeded
/// questions without shipping the list across the wire.
@MainActor
final class InMessageTurnModel: ObservableObject {
    enum Phase: Equatable { case answering, revealing(Bool), done }

    @Published private(set) var phase: Phase = .answering
    @Published private(set) var match: Match
    @Published private(set) var selectedIndex: Int?

    let questions: [Question]
    let localSlot: PlayerSlot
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

    func answer(_ index: Int) {
        guard case .answering = phase, let q = currentQuestion else { return }
        selectedIndex = index
        let elapsed = Date().timeIntervalSince(start)
        let correct = index == q.correctIndex
        let pts = Scoring.points(correct: correct, difficulty: q.difficulty, secondsTaken: elapsed)
        match.recordAnswer(AnsweredQuestion(questionID: q.id, roundIndex: round, chosenIndex: index,
                                            correct: correct, secondsTaken: elapsed, pointsAwarded: pts), by: localSlot)
        phase = .revealing(correct)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.selectedIndex = nil
            if self.match.answersGiven(by: self.localSlot) >= self.match.totalRounds {
                self.phase = .done
                if !self.match.isComplete { self.match.currentResponder = self.localSlot.opponent }
                self.onComplete(self.match)
            } else {
                self.start = Date()
                self.phase = .answering
            }
        }
    }
}

struct InMessageTriviaView: View {
    @StateObject private var model: InMessageTurnModel

    init(match: Match, bank: QuestionBank, localSlot: PlayerSlot, onComplete: @escaping (Match) -> Void) {
        _model = StateObject(wrappedValue: InMessageTurnModel(match: match, bank: bank, localSlot: localSlot, onComplete: onComplete))
    }

    var body: some View {
        ZStack {
            ZapTheme.background.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Label("Round \(min(model.round + 1, model.match.totalRounds))/\(model.match.totalRounds)",
                          systemImage: "bolt.fill")
                        .font(.caption.weight(.bold)).foregroundStyle(ZapTheme.voltYellow)
                    Spacer()
                    Text("You: \(model.localScore)").font(.caption.weight(.heavy)).foregroundStyle(model.accent)
                }.padding(.horizontal, 16).padding(.top, 12)

                Spacer()
                Text(model.currentQuestion?.prompt ?? "")
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .foregroundStyle(ZapTheme.ink).multilineTextAlignment(.center)
                    .padding(16)
                Spacer()
                VStack(spacing: 10) {
                    ForEach(Array((model.currentQuestion?.answers ?? []).enumerated()), id: \.offset) { i, text in
                        tile(i, text)
                    }
                }.padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
    }

    private func tile(_ index: Int, _ text: String) -> some View {
        let revealing: Bool = { if case .revealing = model.phase { return true }; return false }()
        let correctIndex = model.currentQuestion?.correctIndex
        let isCorrect = revealing && index == correctIndex
        let isWrong = revealing && index == model.selectedIndex && index != correctIndex
        let fill: Color = isCorrect ? ZapTheme.correct.opacity(0.85) : isWrong ? ZapTheme.wrong.opacity(0.85) : Color.white.opacity(0.08)
        return Button { model.answer(index) } label: {
            HStack { Text(text).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(ZapTheme.ink); Spacer() }
                .padding(.horizontal, 14).padding(.vertical, 13).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14).fill(fill))
        }.buttonStyle(.plain).disabled(revealing)
    }
}
