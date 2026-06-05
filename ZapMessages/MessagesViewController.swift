import UIKit
import SwiftUI
import Messages
import ZapCore

/// iMessage entry point for Zap. Decodes a `Match` from the bubble URL, shows
/// the landing UI, embeds a full in-bubble trivia turn, and sends the updated
/// match back as a new bubble. Modeled on Pinline's MessagesViewController but
/// far lighter (text + light effects, no SceneKit).
final class MessagesViewController: MSMessagesAppViewController {

    // ZapCore's bundled content snapshot — identical on both participants, so
    // the seeded question order agrees without shipping questions in the bubble.
    private let bank: QuestionBank = ContentStore.offlineBank(bundledPacksDirectory: nil)

    private var currentMatch: Match?
    private var isPlayingTurn = false
    private var didJustSendTurn = false
    private var childVC: UIViewController?

    // MARK: - Lifecycle

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        if applyScreenshotStubIfNeeded(conversation) { return }
        decodeMatch(from: conversation.selectedMessage)
        presentLanding(triggerMessage: conversation.selectedMessage)
    }

    override func didReceive(_ message: MSMessage, conversation: MSConversation) {
        decodeMatch(from: message)
        didJustSendTurn = false
        if !isPlayingTurn { presentLanding(triggerMessage: message) }
    }

    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        // Don't let the drawer collapse mid-turn.
        if presentationStyle == .compact && isPlayingTurn {
            DispatchQueue.main.async { [weak self] in self?.requestPresentationStyle(.expanded) }
        }
    }

    // MARK: - Decode

    private func decodeMatch(from message: MSMessage?) {
        guard let url = message?.url,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name == "zap_match" })?.value,
              let decoded = MatchPayloadCodec.decode(raw) else { return }
        // Anti-tamper (persisted) + in-memory guard: never step backward to an
        // older state for the same match. Re-opening the bubble you just played
        // (before sending) must NOT revert to "your turn".
        var resolved = IMessageMatchBridge.resolveIncomingMatch(decoded)
        if let cur = currentMatch, cur.id == resolved.id, cur.totalAnswers > resolved.totalAnswers {
            resolved = cur
        }
        currentMatch = resolved
    }

    // MARK: - Landing

    private func presentLanding(triggerMessage: MSMessage?) {
        let state = landingState(triggerMessage: triggerMessage)
        let view = IMessageLandingView(
            state: state,
            categories: bank.categories,
            onCreate: { [weak self] in self?.createMatch(categoryID: $0) },
            onTakeTurn: { [weak self] in self?.startTurn(match: $0, slot: $1) },
            onRematch: { [weak self] in self?.rematch(prior: $0) }
        )
        embed(UIHostingController(rootView: view))
    }

    private func landingState(triggerMessage: MSMessage?) -> IMessageLandingView.State {
        guard let match = currentMatch else { return .newChallenge }
        if match.isComplete { return .complete(match) }
        if didJustSendTurn { return .waiting(match) }
        let slot = viewerSlot(for: match)
        // One question per bubble: it's your turn only when you're the current
        // responder. Otherwise you've answered and it's the opponent's move.
        if match.currentResponder == slot { return .takeTurn(match, slot) }
        return .waiting(match)
    }

    /// The originator is always slot one; everyone else is slot two.
    private func viewerSlot(for match: Match) -> PlayerSlot {
        guard let originator = match.iMessageOriginatorId,
              let local = activeConversation?.localParticipantIdentifier.uuidString else { return .two }
        return originator == local ? .one : .two
    }

    // MARK: - Actions

    private func createMatch(categoryID: String) {
        let myId = activeConversation?.localParticipantIdentifier.uuidString ?? UUID().uuidString
        var me = Player(id: myId, displayName: "You", colorHex: "FFD400")
        var opp = Player(id: UUID().uuidString, displayName: "Challenger", colorHex: "1FB6FF")
        Player.stampDistinctColors(p1: &me, p2: &opp)
        let match = Match(categoryID: categoryID, totalRounds: 7, player1: me, player2: opp, iMessageOriginatorId: myId)
        IMessageMatchBridge.recordMatchProgress(match)
        requestPresentationStyle(.expanded)
        startTurn(match: match, slot: .one)
    }

    private func rematch(prior: Match) {
        let myId = activeConversation?.localParticipantIdentifier.uuidString ?? UUID().uuidString
        let id = UUID.deterministicRematchID(from: prior.id)
        let match = Match(id: id, categoryID: prior.categoryID, totalRounds: prior.totalRounds,
                          player1: prior.player1, player2: prior.player2, iMessageOriginatorId: myId)
        IMessageMatchBridge.recordMatchProgress(match)
        requestPresentationStyle(.expanded)
        startTurn(match: match, slot: .one)
    }

    private func startTurn(match: Match, slot: PlayerSlot) {
        isPlayingTurn = true
        requestPresentationStyle(.expanded)
        let view = InMessageTriviaView(match: match, bank: bank, localSlot: slot) { [weak self] updated in
            self?.completeTurn(updated)
        }
        embed(UIHostingController(rootView: view))
    }

    private func completeTurn(_ match: Match) {
        isPlayingTurn = false
        currentMatch = match
        didJustSendTurn = true
        IMessageMatchBridge.recordMatchProgress(match)
        sendBubble(match)
        presentLanding(triggerMessage: nil)
        DispatchQueue.main.async { [weak self] in self?.requestPresentationStyle(.compact) }
    }

    // MARK: - Send

    private func sendBubble(_ match: Match) {
        guard let conversation = activeConversation else { return }
        let message = MSMessage(session: conversation.selectedMessage?.session ?? MSSession())
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "zap_match", value: MatchPayloadCodec.encode(match))]
        message.url = comps.url

        let layout = MSMessageTemplateLayout()
        layout.image = MessageImageBuilder.image(for: match)
        layout.caption = match.isComplete ? "⚡ Zap · Final" : "⚡ Zap Trivia"
        layout.subcaption = "\(match.score(for: .one)) – \(match.score(for: .two))"
        layout.trailingCaption = match.isComplete ? "Tap for rematch" : "Your turn!"
        message.layout = layout
        message.summaryText = "Zap trivia turn"
        conversation.insert(message) { _ in }
    }

    // MARK: - Screenshot stub

    private func applyScreenshotStubIfNeeded(_ conversation: MSConversation) -> Bool {
        guard let mode = IMessageScreenshotStub.current else { return false }
        switch mode {
        case .landingTakeTurn:
            currentMatch = IMessageScreenshotStub.syntheticInProgressMatch()
            let view = IMessageLandingView(state: .takeTurn(currentMatch!, .two), categories: bank.categories,
                                           onCreate: { _ in }, onTakeTurn: { _, _ in }, onRematch: { _ in })
            embed(UIHostingController(rootView: view))
        case .inProgressBubble, .gameOverBubble:
            let match = mode == .gameOverBubble
                ? IMessageScreenshotStub.syntheticGameOverMatch()
                : IMessageScreenshotStub.syntheticInProgressMatch()
            let state: IMessageLandingView.State = mode == .gameOverBubble ? .complete(match) : .waiting(match)
            let view = IMessageLandingView(state: state, categories: bank.categories,
                                           onCreate: { _ in }, onTakeTurn: { _, _ in }, onRematch: { _ in })
            embed(UIHostingController(rootView: view))
        }
        return true
    }

    // MARK: - Child embedding

    private func embed(_ vc: UIViewController) {
        childVC?.willMove(toParent: nil)
        childVC?.view.removeFromSuperview()
        childVC?.removeFromParent()
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        childVC = vc
    }
}
