import Foundation

/// A player's answer to one question in a match, plus the press-your-luck card
/// draw it earned. The trivia answer decides whether (and, in realtime, who)
/// gets to draw; the draw decides the points. `pointsAwarded` is the banked pot
/// for the round (0 on a wrong answer, a lost race, or a Zap bust).
///
/// `drawSeed` + `drawnSlots` capture the exact draw so the opponent can replay
/// it (grid + flip order + reveal) deterministically from the seed alone.
public struct AnsweredQuestion: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID { questionID }
    public let questionID: UUID
    public let roundIndex: Int
    public let chosenIndex: Int       // -1 == timed out / no answer
    public let correct: Bool
    public let secondsTaken: Double
    public let pointsAwarded: Int     // banked card pot for the round
    public let drawSeed: UInt64?      // grid seed for the draw phase (nil = no draw)
    public let drawnSlots: [Int]      // slots flipped, in order

    public init(
        questionID: UUID,
        roundIndex: Int,
        chosenIndex: Int,
        correct: Bool,
        secondsTaken: Double,
        pointsAwarded: Int,
        drawSeed: UInt64? = nil,
        drawnSlots: [Int] = []
    ) {
        self.questionID = questionID
        self.roundIndex = roundIndex
        self.chosenIndex = chosenIndex
        self.correct = correct
        self.secondsTaken = secondsTaken
        self.pointsAwarded = pointsAwarded
        self.drawSeed = drawSeed
        self.drawnSlots = drawnSlots
    }

    public var timedOut: Bool { chosenIndex < 0 }

    /// Reconstruct the draw outcome from the stored seed + slots.
    public var drawOutcome: DrawOutcome? {
        guard let drawSeed else { return nil }
        return CardGrid(seed: drawSeed).outcome(drawn: drawnSlots)
    }

    // Backward-compatible Codable: older payloads have no draw fields.
    private enum CodingKeys: String, CodingKey {
        case questionID, roundIndex, chosenIndex, correct, secondsTaken, pointsAwarded, drawSeed, drawnSlots
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        questionID = try c.decode(UUID.self, forKey: .questionID)
        roundIndex = try c.decode(Int.self, forKey: .roundIndex)
        chosenIndex = try c.decode(Int.self, forKey: .chosenIndex)
        correct = try c.decode(Bool.self, forKey: .correct)
        secondsTaken = try c.decode(Double.self, forKey: .secondsTaken)
        pointsAwarded = try c.decode(Int.self, forKey: .pointsAwarded)
        drawSeed = try c.decodeIfPresent(UInt64.self, forKey: .drawSeed)
        drawnSlots = (try? c.decodeIfPresent([Int].self, forKey: .drawnSlots)) ?? []
        // Peer-supplied: keep every number inside a range the game can produce
        // so score sums cannot overflow and slot/length abuse cannot reach views.
        guard secondsTaken.isFinite,
              (0...MatchLimits.maxPointsAwarded).contains(pointsAwarded),
              drawnSlots.count <= CardGrid.size else {
            throw DecodingError.dataCorruptedError(forKey: .pointsAwarded, in: c,
                                                   debugDescription: "answer outside sanity bounds")
        }
    }
}
