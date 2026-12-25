import MillerSuite
import SwiftUI
import ZapCore
import MillerKit

struct ResultsView: View {
    @EnvironmentObject private var sound: SoundManager
    @EnvironmentObject private var rating: RatingManager
    let match: Match
    let category: TriviaCategory?
    let onAgain: () -> Void
    let onMenu: () -> Void

    @State private var appear = false
    @StateObject private var effects = ZapEffectsController()

    var body: some View {
        ZStack {
            VStack(spacing: 22) {
                Spacer()
                MatchResultView(match: match, categoryTitle: category?.title, effects: effects)
                Spacer()
                VStack(spacing: 12) {
                    Button("Play Again", action: { sound.tap(); onAgain() })
                        .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltYellow))
                        .accessibilityIdentifier("results.playAgain")
                    Button("Main Menu", action: { sound.tap(); onMenu() })
                        .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
                        .accessibilityIdentifier("results.menu")
                }
                .padding(.horizontal, 36).padding(.bottom, 24)
            }
            .scaleEffect(appear ? 1 : 0.9)
            .opacity(appear ? 1 : 0)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: appear)

            ZapEffectsView(controller: effects)
        }
        .onAppear {
            appear = true
            // Reaching the results screen means a match was played to the end —
            // the completed outcome this app exists to produce.
            rating.recordSignificantAction()
            PlansOffer.center.finishedSomething()
        }
        // The ask rides the same appearance, so it can only land on the results
        // screen and never mid-question.
        .requestReviewAfterSuccess(rating, when: appear && PlansOffer.center.mayAskForReview)
    }
}
