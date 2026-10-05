import Foundation
import ZapCore

/// Pure turn-state decisions for the iMessage extension, kept free of
/// `MSMessagesAppViewController` so they can be unit-tested from the app's
/// test target (Shared/ is compiled into both the app and the extension).
enum IMessageTurnLogic {

    /// What the extension's landing screen should offer.
    enum Landing: Equatable {
        case newChallenge
        case sendTurn(Match)                            // played but not yet sent
        case watchOpponent(Match, you: PlayerSlot, opponent: PlayerSlot) // replay their draw first
        case takeTurn(Match, PlayerSlot)
        case waiting(Match)
        case complete(Match)
    }

    struct Decision: Equatable {
        let landing: Landing
        /// True when the stored pending turn is stale and must be cleared.
        let clearPending: Bool
    }

    /// A pending (played-but-unsent) turn is superseded once the conversation's
    /// current state for the same match is already past it.
    static func pendingIsSuperseded(_ pending: Match, by current: Match?) -> Bool {
        guard let current else { return false }
        return current.id == pending.id && current.totalAnswers > pending.totalAnswers
    }

    /// Never step backward: if we already hold a newer state of the same match
    /// in memory, keep it over an older incoming one.
    static func preferNewer(current: Match?, incoming: Match) -> Match {
        if let current, current.id == incoming.id, current.totalAnswers > incoming.totalAnswers { return current }
        return incoming
    }

    /// The landing decision. A played-but-unsent turn takes priority — offer to
    /// (re)send it, never to replay — unless the opponent has already moved past it.
    static func landing(pending: Match?, current: Match?, viewerSlot: (Match) -> PlayerSlot) -> Decision {
        var clear = false
        if let pending {
            if pendingIsSuperseded(pending, by: current) {
                clear = true
            } else {
                return Decision(landing: .sendTurn(pending), clearPending: false)
            }
        }
        guard let match = current else { return Decision(landing: .newChallenge, clearPending: clear) }
        if match.isComplete { return Decision(landing: .complete(match), clearPending: clear) }
        let slot = viewerSlot(match)
        // One question per bubble: it's your turn only when you're the current
        // responder. Otherwise you've answered and it's the opponent's move.
        if match.currentResponder == slot {
            // If the opponent just made a card draw, replay it before your turn.
            if let last = match.answersByPlayer[slot.opponent]?.last, last.drawSeed != nil, !last.drawnSlots.isEmpty {
                return Decision(landing: .watchOpponent(match, you: slot, opponent: slot.opponent), clearPending: clear)
            }
            return Decision(landing: .takeTurn(match, slot), clearPending: clear)
        }
        return Decision(landing: .waiting(match), clearPending: clear)
    }

    /// The originator is always slot one; everyone else (or an unknown
    /// originator / local id) is slot two.
    static func viewerSlot(originatorId: String?, localId: String?) -> PlayerSlot {
        guard let originatorId, let localId else { return .two }
        return originatorId == localId ? .one : .two
    }
}
