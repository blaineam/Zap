import UIKit
import SwiftUI
import Messages
import ZapCore

#if ZAP_TESTS_HOST
@testable import Zap
#endif

/// iMessage entry point for Zap. Decodes a `Match` from the bubble URL, shows
/// the landing UI, embeds a full in-bubble trivia turn, and sends the updated
/// match back as a new bubble. Modeled on Pinline's MessagesViewController but
/// far lighter (text + light effects, no SceneKit).
final class MessagesViewController: MSMessagesAppViewController {

    // ZapCore's bundled content snapshot — identical on both participants, so
    // the seeded question order agrees without shipping questions in the bubble.
    private let bank: QuestionBank = ContentStore.offlineBank(bundledPacksDirectory: nil)

    // Internal (not private) so the unit tests can observe controller state.
    var currentMatch: Match?
    var isPlayingTurn = false
    var didJustSendTurn = false
    private var childVC: UIViewController?
    var embeddedViewController: UIViewController? { childVC }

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
        // The opponent responded past our pending turn → it's been superseded,
        // clear it so we don't keep offering to re-send a turn that's now stale.
        if let pending = IMessageMatchBridge.loadPendingTurn(),
           IMessageTurnLogic.pendingIsSuperseded(pending, by: currentMatch) {
            IMessageMatchBridge.clearPendingTurn()
        }
        if !isPlayingTurn { presentLanding(triggerMessage: message) }
    }

    override func didStartSending(_ message: MSMessage, conversation: MSConversation) {
        // The composed turn actually went out — clear the pending so the UI
        // shows "waiting", not "send again".
        IMessageMatchBridge.clearPendingTurn()
        didJustSendTurn = true
    }

    override func didCancelSending(_ message: MSMessage, conversation: MSConversation) {
        // They deleted the composed turn before sending it — keep the pending
        // and re-offer "Send my turn" (never a replay).
        presentLanding(triggerMessage: conversation.selectedMessage)
    }

    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        // Don't let the drawer collapse mid-turn.
        if presentationStyle == .compact && isPlayingTurn {
            DispatchQueue.main.async { [weak self] in self?.requestPresentationStyle(.expanded) }
        }
    }

    // MARK: - Decode

    func decodeMatch(from message: MSMessage?) {
        guard let url = message?.url,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name == "zap_match" })?.value,
              let decoded = MatchPayloadCodec.decode(raw) else { return }
        // Anti-tamper (persisted) + in-memory guard: never step backward to an
        // older state for the same match. Re-opening the bubble you just played
        // (before sending) must NOT revert to "your turn".
        let resolved = IMessageMatchBridge.resolveIncomingMatch(decoded)
        currentMatch = IMessageTurnLogic.preferNewer(current: currentMatch, incoming: resolved)
    }

    // MARK: - Landing

    func presentLanding(triggerMessage: MSMessage?) {
        let state = landingState(triggerMessage: triggerMessage)
        let view = IMessageLandingView(
            state: state,
            categories: bank.categories,
            onCreate: { [weak self] in self?.createMatch(categoryID: $0) },
            onTakeTurn: { [weak self] in self?.startTurn(match: $0, slot: $1) },
            onSendTurn: { [weak self] in self?.sendTurn($0) },
            onRematch: { [weak self] in self?.rematch(prior: $0) },
            lockedCategoryIDs: PackAccessMirror.lockedCategoryIDs(in: bank.categories.map(\.id), catalog: .live)
        )
        embed(UIHostingController(rootView: view))
    }

    func landingState(triggerMessage: MSMessage?) -> IMessageLandingView.State {
        // A played-but-unsent turn takes priority — offer to (re)send it, never
        // to replay. It's cleared when actually sent (didStartSending) or when
        // the opponent's response arrives (didReceive). This is what makes
        // "delete the composed message, re-open" offer Send again instead of
        // dead-ending on "waiting" or letting you answer twice.
        // The decision itself lives in IMessageTurnLogic (unit-tested).
        let decision = IMessageTurnLogic.landing(pending: IMessageMatchBridge.loadPendingTurn(),
                                                 current: currentMatch,
                                                 viewerSlot: { self.viewerSlot(for: $0) })
        if decision.clearPending {
            IMessageMatchBridge.clearPendingTurn() // opponent already moved past it
        }
        switch decision.landing {
        case .newChallenge: return .newChallenge
        case .sendTurn(let m): return .sendTurn(m)
        case .watchOpponent(let m, let you, let opp): return .watchOpponent(m, you, opp)
        case .takeTurn(let m, let slot): return .takeTurn(m, slot)
        case .waiting(let m): return .waiting(m)
        case .complete(let m): return .complete(m)
        }
    }

    /// The originator is always slot one; everyone else is slot two.
    private func viewerSlot(for match: Match) -> PlayerSlot {
        #if targetEnvironment(simulator)
        // The Simulator's Messages test harness gives BOTH conversation sides
        // the SAME localParticipantIdentifier, so identity can't distinguish the
        // players — both resolve to the originator and each sees "waiting"
        // (deadlock). For testability, treat whoever opens the bubble as the
        // current responder so you can alternate turns by switching sides.
        // Real devices have distinct identifiers and use the identity path.
        return match.currentResponder
        #else
        return IMessageTurnLogic.viewerSlot(originatorId: match.iMessageOriginatorId,
                                            localId: activeConversation?.localParticipantIdentifier.uuidString)
        #endif
    }

    // MARK: - Actions

    func createMatch(categoryID: String) {
        IMessageMatchBridge.clearPendingTurn() // fresh match — drop any stale pending
        let myId = activeConversation?.localParticipantIdentifier.uuidString ?? UUID().uuidString
        var me = Player(id: myId, displayName: "You", colorHex: "FFD400")
        var opp = Player(id: UUID().uuidString, displayName: "Challenger", colorHex: "1FB6FF")
        Player.stampDistinctColors(p1: &me, p2: &opp)
        let match = Match(categoryID: categoryID, totalRounds: 7, player1: me, player2: opp, iMessageOriginatorId: myId)
        IMessageMatchBridge.recordMatchProgress(match)
        requestPresentationStyle(.expanded)
        startTurn(match: match, slot: .one)
    }

    func rematch(prior: Match) {
        IMessageMatchBridge.clearPendingTurn()
        let myId = activeConversation?.localParticipantIdentifier.uuidString ?? UUID().uuidString
        let id = UUID.deterministicRematchID(from: prior.id)
        let match = Match(id: id, categoryID: prior.categoryID, totalRounds: prior.totalRounds,
                          player1: prior.player1, player2: prior.player2, iMessageOriginatorId: myId)
        IMessageMatchBridge.recordMatchProgress(match)
        requestPresentationStyle(.expanded)
        startTurn(match: match, slot: .one)
    }

    func startTurn(match: Match, slot: PlayerSlot) {
        isPlayingTurn = true
        requestPresentationStyle(.expanded)
        let view = InMessageTriviaView(match: match, bank: bank, localSlot: slot) { [weak self] updated in
            self?.completeTurn(updated)
        }
        embed(UIHostingController(rootView: view))
    }

    func completeTurn(_ match: Match) {
        isPlayingTurn = false
        currentMatch = match
        didJustSendTurn = true
        IMessageMatchBridge.recordMatchProgress(match)
        // Remember the played-but-unsent turn so we can offer to (re)send it if
        // the user deletes the composed message. Cleared in didStartSending.
        IMessageMatchBridge.savePendingTurn(match)
        sendBubble(match)
        presentLanding(triggerMessage: nil)
        DispatchQueue.main.async { [weak self] in self?.requestPresentationStyle(.compact) }
    }

    /// Re-insert the played turn so the user can send it (e.g. after deleting the
    /// composed message). Never replays — the answer is already locked.
    func sendTurn(_ match: Match) {
        sendBubble(match)
        DispatchQueue.main.async { [weak self] in self?.requestPresentationStyle(.compact) }
    }

    // MARK: - Send

    private func sendBubble(_ match: Match) {
        guard let conversation = activeConversation else { return }
        let message = Self.makeMessage(for: match, session: conversation.selectedMessage?.session ?? MSSession())
        conversation.insert(message) { _ in }
    }

    /// The bubble for `match`: payload URL plus the template layout.
    static func makeMessage(for match: Match, session: MSSession) -> MSMessage {
        let message = MSMessage(session: session)
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "zap_match", value: MatchPayloadCodec.encode(match))]
        message.url = comps.url

        let layout = MSMessageTemplateLayout()
        layout.image = MessageImageBuilder.image(for: match)
        layout.caption = match.isComplete ? "⚡ Zap · Final" : "⚡ Zap Trivia"
        layout.subcaption = "\(match.score(for: .one)) – \(match.score(for: .two))"
        layout.trailingCaption = match.isComplete ? String(localized: "Tap for rematch") : String(localized: "Your turn!")
        message.layout = layout
        message.summaryText = String(localized: "Zap trivia turn")
        return message
    }

    // MARK: - Screenshot stub

    func applyScreenshotStubIfNeeded(_ conversation: MSConversation) -> Bool {
        guard let mode = IMessageScreenshotStub.current else { return false }
        switch mode {
        case .landingTakeTurn:
            currentMatch = IMessageScreenshotStub.syntheticTakeTurnMatch()
            let view = IMessageLandingView(state: .takeTurn(currentMatch!, .two), categories: bank.categories,
                                           onCreate: { _ in }, onTakeTurn: { _, _ in }, onSendTurn: { _ in }, onRematch: { _ in })
            embed(UIHostingController(rootView: view))
        case .inProgressBubble, .gameOverBubble:
            let match = mode == .gameOverBubble
                ? IMessageScreenshotStub.syntheticGameOverMatch()
                : IMessageScreenshotStub.syntheticInProgressMatch()
            let state: IMessageLandingView.State = mode == .gameOverBubble ? .complete(match) : .waiting(match)
            let view = IMessageLandingView(state: state, categories: bank.categories,
                                           onCreate: { _ in }, onTakeTurn: { _, _ in }, onSendTurn: { _ in }, onRematch: { _ in })
            embed(UIHostingController(rootView: view))
        case .expandedQuestion, .expandedDraw:
            let match = IMessageScreenshotStub.syntheticFreshMatch()
            currentMatch = match
            let view = InMessageTriviaView(match: match, bank: bank, localSlot: .one,
                                           screenshotDraw: mode == .expandedDraw) { _ in }
            embed(UIHostingController(rootView: view))
            requestPresentationStyle(.expanded)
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
