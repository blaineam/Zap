import Foundation
import ZapCore

/// Forces the ZapMessages extension into a known visual state for deterministic
/// App Store screenshots. The capture script writes the mode to the extension's
/// UserDefaults; the extension reads it on `willBecomeActive`. Absent in
/// production → zero runtime cost.
public enum IMessageScreenshotStub {
    public static let defaultsKey = "zapIMessageScreenshotMode"

    public enum Mode: String {
        case landingTakeTurn  = "landing-take-turn"
        case inProgressBubble = "in-progress-bubble"
        case gameOverBubble   = "game-over-bubble"
        /// Expanded turn: the question card + answer tiles.
        case expandedQuestion = "expanded-question"
        /// Expanded turn: the press-your-luck grid mid-draw.
        case expandedDraw     = "expanded-draw"
    }

    /// A fresh match on its first question (nobody has answered yet).
    public static func syntheticFreshMatch() -> Match {
        Match(
            categoryID: "general", totalRounds: 7,
            player1: Player(id: "stub.you", displayName: "You", colorHex: "FFD400"),
            player2: Player(id: "stub.opp", displayName: "Riley", colorHex: "1FB6FF"),
            rangeSeed: 0xCAFE
        )
    }

    public static var current: Mode? {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey), !raw.isEmpty else { return nil }
        return Mode(rawValue: raw)
    }

    /// In-progress match: You lead 540–410, opponent to answer next.
    public static func syntheticInProgressMatch() -> Match {
        var match = Match(
            categoryID: "science", totalRounds: 7,
            player1: Player(id: "stub.you", displayName: "You", colorHex: "FFD400"),
            player2: Player(id: "stub.opp", displayName: "Riley", colorHex: "1FB6FF"),
            rangeSeed: 0xC0FFEE
        )
        match.answersByPlayer[.one] = stubAnswers([true, true, false, true], pts: [200, 180, 0, 160])
        match.answersByPlayer[.two] = stubAnswers([true, false, true], pts: [150, 0, 260])
        match.currentResponder = .two
        return match
    }

    /// Your turn, seen from slot two: Riley started the match and leads, you
    /// answer next. (The in-progress match above is the originator's view.)
    public static func syntheticTakeTurnMatch() -> Match {
        var match = Match(
            categoryID: "science", totalRounds: 7,
            player1: Player(id: "stub.opp", displayName: "Riley", colorHex: "FFD400"),
            player2: Player(id: "stub.you", displayName: "You", colorHex: "1FB6FF"),
            rangeSeed: 0xC0FFEE
        )
        match.answersByPlayer[.one] = stubAnswers([true, true, false, true], pts: [3, 2, 0, 3])
        match.answersByPlayer[.two] = stubAnswers([true, false, true], pts: [2, 0, 3])
        match.currentResponder = .two
        return match
    }

    /// Finished match: You win 980–760.
    public static func syntheticGameOverMatch() -> Match {
        var match = Match(
            categoryID: "general", totalRounds: 7,
            player1: Player(id: "stub.you", displayName: "You", colorHex: "FFD400"),
            player2: Player(id: "stub.opp", displayName: "Riley", colorHex: "1FB6FF"),
            rangeSeed: 0xBADA55
        )
        match.answersByPlayer[.one] = stubAnswers(Array(repeating: true, count: 7),
                                                  pts: [180, 160, 120, 140, 120, 140, 120])
        match.answersByPlayer[.two] = stubAnswers([true, true, false, true, true, false, true],
                                                  pts: [150, 120, 0, 130, 120, 0, 140])
        match.outcome = .player1Won
        return match
    }

    private static func stubAnswers(_ correct: [Bool], pts: [Int]) -> [AnsweredQuestion] {
        correct.enumerated().map { i, c in
            AnsweredQuestion(questionID: UUID(), roundIndex: i, chosenIndex: c ? 0 : 1,
                             correct: c, secondsTaken: 3.2, pointsAwarded: pts[i])
        }
    }
}
