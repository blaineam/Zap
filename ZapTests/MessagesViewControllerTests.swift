import XCTest
import SwiftUI
import Messages
import ZapCore
@testable import Zap

/// Drives the real `MessagesViewController` (compiled into this bundle from
/// ZapMessages/) with hand-built `MSMessage`s. `MSConversation` has no public
/// initialiser, so a bare instance is created through the ObjC runtime — the
/// controller's decode/route paths never read from it.
@MainActor
final class MessagesViewControllerTests: XCTestCase {
    private var td: TestDefaults!
    private let stubKey = IMessageScreenshotStub.defaultsKey

    override func setUp() {
        td = TestDefaults()
        IMessageMatchBridge.defaultsOverride = td.defaults
        UserDefaults.standard.removeObject(forKey: stubKey)
    }

    override func tearDown() {
        IMessageMatchBridge.defaultsOverride = nil
        UserDefaults.standard.removeObject(forKey: stubKey)
        td.tearDown()
    }

    // MARK: Helpers

    private func makeController() -> MessagesViewController {
        let vc = MessagesViewController()
        vc.loadViewIfNeeded()
        return vc
    }

    private func conversation() -> MSConversation {
        (NSClassFromString("MSConversation") as! NSObject.Type).init() as! MSConversation
    }

    private func message(for match: Match) -> MSMessage {
        let m = MSMessage()
        m.url = URL(string: "https://example.com/x?zap_match=\(MatchPayloadCodec.encode(match).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)")
        return m
    }

    private func landing(_ vc: MessagesViewController) -> IMessageLandingView.State? {
        (vc.embeddedViewController as? UIHostingController<IMessageLandingView>)?.rootView.state
    }

    private func kind(_ s: IMessageLandingView.State?) -> String {
        switch s {
        case .newChallenge?: return "newChallenge"
        case .watchOpponent?: return "watchOpponent"
        case .takeTurn?: return "takeTurn"
        case .sendTurn?: return "sendTurn"
        case .waiting?: return "waiting"
        case .complete?: return "complete"
        case nil: return "none"
        }
    }

    private func matchOf(_ s: IMessageLandingView.State?) -> Match? {
        switch s {
        case .watchOpponent(let m, _, _)?, .takeTurn(let m, _)?, .sendTurn(let m)?, .waiting(let m)?, .complete(let m)?: return m
        default: return nil
        }
    }

    private func fresh() -> Match { Fixtures.match(rounds: 3, originator: "orig") }

    private func advanced(_ m: Match, answers: Int) -> Match {
        var m = m
        for i in 0..<answers {
            m.recordAnswer(Fixtures.answer(true, pts: 2, round: i / 2), by: i % 2 == 0 ? .one : .two)
        }
        return m
    }

    // MARK: Receiving bubbles

    func testIncomingBubbleDecodesAndOffersTheTurn() {
        let vc = makeController()
        let m = advanced(fresh(), answers: 1)
        vc.didReceive(message(for: m), conversation: conversation())
        XCTAssertEqual(vc.currentMatch, m)
        XCTAssertEqual(kind(landing(vc)), "takeTurn")
        XCTAssertFalse(vc.didJustSendTurn)
    }

    func testOpponentsDrawIsReplayedBeforeYourTurn() {
        let vc = makeController()
        var m = fresh()
        m.recordAnswer(Fixtures.answer(true, pts: 3, round: 0, draw: (m.gridSeed(round: 0), [0, 1])), by: .one)
        vc.didReceive(message(for: m), conversation: conversation())
        XCTAssertEqual(kind(landing(vc)), "watchOpponent")
    }

    func testCompleteMatchShowsTheResult() {
        let vc = makeController()
        let m = advanced(fresh(), answers: 6)
        XCTAssertTrue(m.isComplete)
        vc.didReceive(message(for: m), conversation: conversation())
        XCTAssertEqual(kind(landing(vc)), "complete")
    }

    func testBubbleWithoutPayloadFallsBackToNewChallenge() {
        let vc = makeController()
        let junk = MSMessage()
        junk.url = URL(string: "https://example.com/?other=1")
        vc.didReceive(junk, conversation: conversation())
        XCTAssertNil(vc.currentMatch)
        XCTAssertEqual(kind(landing(vc)), "newChallenge")

        let garbled = MSMessage()
        garbled.url = URL(string: "https://example.com/?zap_match=z.@@@@")
        vc.didReceive(garbled, conversation: conversation())
        XCTAssertNil(vc.currentMatch)

        vc.didReceive(MSMessage(), conversation: conversation())
        XCTAssertNil(vc.currentMatch, "A bubble with no URL at all is ignored")
    }

    func testReplayedOlderBubbleNeverStepsBack() {
        let vc = makeController()
        let base = fresh()
        let older = advanced(base, answers: 1), newer = advanced(base, answers: 3)
        vc.didReceive(message(for: newer), conversation: conversation())
        vc.didReceive(message(for: older), conversation: conversation())
        XCTAssertEqual(vc.currentMatch?.totalAnswers, 3, "Re-opening an old bubble must not revert the match")
    }

    func testPersistedProgressBeatsAReplayedBubbleAfterRelaunch() {
        let base = fresh()
        IMessageMatchBridge.recordMatchProgress(advanced(base, answers: 3))
        let vc = makeController()   // fresh controller: no in-memory state
        vc.didReceive(message(for: advanced(base, answers: 1)), conversation: conversation())
        XCTAssertEqual(vc.currentMatch?.totalAnswers, 3, "Anti-tamper snapshot wins over a stale bubble")
    }

    func testPendingTurnIsOfferedAgainInsteadOfReplaying() {
        let vc = makeController()
        let played = advanced(fresh(), answers: 1)
        IMessageMatchBridge.savePendingTurn(played)
        vc.presentLanding(triggerMessage: nil)
        XCTAssertEqual(kind(landing(vc)), "sendTurn")
        XCTAssertEqual(matchOf(landing(vc)), played)
    }

    func testOpponentsReplySupersedesAndClearsThePendingTurn() {
        let vc = makeController()
        let base = fresh()
        let played = advanced(base, answers: 1)
        IMessageMatchBridge.savePendingTurn(played)
        vc.didReceive(message(for: advanced(base, answers: 2)), conversation: conversation())
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        XCTAssertEqual(kind(landing(vc)), "takeTurn")
    }

    func testDidStartSendingClearsPendingAndMarksSent() {
        let vc = makeController()
        IMessageMatchBridge.savePendingTurn(advanced(fresh(), answers: 1))
        vc.didStartSending(MSMessage(), conversation: conversation())
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        XCTAssertTrue(vc.didJustSendTurn)
    }

    func testDidCancelSendingReoffersTheSend() {
        let vc = makeController()
        IMessageMatchBridge.savePendingTurn(advanced(fresh(), answers: 1))
        vc.didCancelSending(MSMessage(), conversation: conversation())
        XCTAssertEqual(kind(landing(vc)), "sendTurn")
        XCTAssertNotNil(IMessageMatchBridge.loadPendingTurn(), "Cancelling must keep the played turn")
    }

    func testBecomingActiveWithNoBubbleOffersANewChallenge() {
        let vc = makeController()
        vc.willBecomeActive(with: conversation())
        XCTAssertEqual(kind(landing(vc)), "newChallenge")
    }

    func testBecomingActiveUnderAScreenshotStubShowsTheStubScene() {
        UserDefaults.standard.set(IMessageScreenshotStub.Mode.gameOverBubble.rawValue, forKey: stubKey)
        let vc = makeController()
        vc.willBecomeActive(with: conversation())
        XCTAssertEqual(kind(landing(vc)), "complete")
    }

    // MARK: Starting and finishing turns

    func testCreateMatchStartsATurnAndDropsStalePending() {
        let vc = makeController()
        IMessageMatchBridge.savePendingTurn(fresh())
        vc.createMatch(categoryID: "general")
        XCTAssertTrue(vc.isPlayingTurn)
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        XCTAssertTrue(vc.embeddedViewController is UIHostingController<InMessageTriviaView>)
    }

    func testRematchStartsAnInMessageTurn() {
        let vc = makeController()
        vc.rematch(prior: advanced(fresh(), answers: 6))
        XCTAssertTrue(vc.isPlayingTurn)
        XCTAssertTrue(vc.embeddedViewController is UIHostingController<InMessageTriviaView>)
    }

    func testCompletingATurnLocksItAndOffersSend() {
        let vc = makeController()
        vc.startTurn(match: fresh(), slot: .one)
        let played = advanced(fresh(), answers: 1)
        vc.completeTurn(played)
        XCTAssertFalse(vc.isPlayingTurn)
        XCTAssertTrue(vc.didJustSendTurn)
        XCTAssertEqual(vc.currentMatch, played)
        XCTAssertEqual(IMessageMatchBridge.loadPendingTurn(), played)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(fresh()).totalAnswers, 0)
        XCTAssertEqual(kind(landing(vc)), "sendTurn")
    }

    func testSendTurnWithoutAConversationIsHarmless() {
        let vc = makeController()
        vc.sendTurn(advanced(fresh(), answers: 1))
        XCTAssertNil(vc.activeConversation)
    }

    func testDrawerCannotCollapseMidTurn() {
        let vc = makeController()
        vc.startTurn(match: fresh(), slot: .one)
        vc.willTransition(to: .compact)   // schedules a re-expand; must not crash or end the turn
        vc.willTransition(to: .expanded)
        XCTAssertTrue(vc.isPlayingTurn)
    }

    // MARK: Landing callbacks route to the controller

    func testLandingCallbacksRouteBackIntoTheController() throws {
        let vc = makeController()
        vc.presentLanding(triggerMessage: nil)
        var view = try XCTUnwrap((vc.embeddedViewController as? UIHostingController<IMessageLandingView>)?.rootView)
        view.onCreate("science")
        XCTAssertTrue(vc.isPlayingTurn)

        vc.completeTurn(advanced(fresh(), answers: 1))
        view = try XCTUnwrap((vc.embeddedViewController as? UIHostingController<IMessageLandingView>)?.rootView)
        view.onSendTurn(fresh())
        view.onTakeTurn(fresh(), .two)
        XCTAssertTrue(vc.isPlayingTurn)
        view.onRematch(advanced(fresh(), answers: 6))
        XCTAssertTrue(vc.isPlayingTurn)
    }

    // MARK: The outgoing bubble

    func testOutgoingBubbleCarriesThePayloadAndCaptions() throws {
        let m = advanced(fresh(), answers: 3)
        let msg = MessagesViewController.makeMessage(for: m, session: MSSession())
        let url = try XCTUnwrap(msg.url)
        let raw = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        XCTAssertEqual(MatchPayloadCodec.decode(raw), m)
        let layout = try XCTUnwrap(msg.layout as? MSMessageTemplateLayout)
        XCTAssertEqual(layout.caption, "⚡ Zap Trivia")
        XCTAssertEqual(layout.subcaption, "\(m.score(for: .one)) – \(m.score(for: .two))")
        XCTAssertEqual(layout.trailingCaption, String(localized: "Your turn!"))
        XCTAssertEqual(layout.image?.size, CGSize(width: 600, height: 360))
        XCTAssertEqual(msg.summaryText, String(localized: "Zap trivia turn"))
    }

    func testFinishedMatchBubbleOffersARematch() throws {
        let m = advanced(fresh(), answers: 6)
        let msg = MessagesViewController.makeMessage(for: m, session: MSSession())
        let layout = try XCTUnwrap(msg.layout as? MSMessageTemplateLayout)
        XCTAssertEqual(layout.caption, "⚡ Zap · Final")
        XCTAssertEqual(layout.trailingCaption, String(localized: "Tap for rematch"))
    }

    // MARK: Screenshot stub

    func testNoStubModeLeavesTheControllerAlone() {
        let vc = makeController()
        XCTAssertFalse(vc.applyScreenshotStubIfNeeded(conversation()))
        XCTAssertNil(vc.embeddedViewController)
    }

    func testEveryStubModeEmbedsItsScene() {
        let expectations: [(IMessageScreenshotStub.Mode, String)] = [
            (.landingTakeTurn, "takeTurn"), (.inProgressBubble, "waiting"), (.gameOverBubble, "complete"),
            (.expandedQuestion, "trivia"), (.expandedDraw, "trivia"),
        ]
        for (mode, expected) in expectations {
            UserDefaults.standard.set(mode.rawValue, forKey: stubKey)
            let vc = makeController()
            XCTAssertTrue(vc.applyScreenshotStubIfNeeded(conversation()), "\(mode)")
            if expected == "trivia" {
                XCTAssertTrue(vc.embeddedViewController is UIHostingController<InMessageTriviaView>, "\(mode)")
            } else {
                XCTAssertEqual(kind(landing(vc)), expected, "\(mode)")
            }
        }
    }

    func testTakeTurnStubSeedsTheViewerAsSlotTwo() {
        UserDefaults.standard.set(IMessageScreenshotStub.Mode.landingTakeTurn.rawValue, forKey: stubKey)
        let vc = makeController()
        _ = vc.applyScreenshotStubIfNeeded(conversation())
        XCTAssertEqual(vc.currentMatch?.player2.displayName, "You")
        XCTAssertEqual(vc.currentMatch?.currentResponder, .two)
        XCTAssertEqual(vc.currentMatch?.answersGiven(by: .one), 4)
        XCTAssertEqual(vc.currentMatch?.answersGiven(by: .two), 3)
    }
}
