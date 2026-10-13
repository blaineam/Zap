import XCTest
import ZapCore
@testable import Zap

final class IMessageScreenshotStubTests: XCTestCase {
    private let key = IMessageScreenshotStub.defaultsKey
    override func tearDown() { UserDefaults.standard.removeObject(forKey: key) }

    func testCurrentModeReadsTheCaptureDefault() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertNil(IMessageScreenshotStub.current)
        UserDefaults.standard.set("", forKey: key)
        XCTAssertNil(IMessageScreenshotStub.current, "An empty value means no stub")
        UserDefaults.standard.set("nonsense", forKey: key)
        XCTAssertNil(IMessageScreenshotStub.current)
        for mode in [IMessageScreenshotStub.Mode.landingTakeTurn, .inProgressBubble, .gameOverBubble, .expandedQuestion, .expandedDraw] {
            UserDefaults.standard.set(mode.rawValue, forKey: key)
            XCTAssertEqual(IMessageScreenshotStub.current, mode)
        }
    }

    func testFreshMatchHasNoAnswers() {
        let m = IMessageScreenshotStub.syntheticFreshMatch()
        XCTAssertEqual(m.totalAnswers, 0)
        XCTAssertFalse(m.isComplete)
        XCTAssertEqual(m.totalRounds, 7)
    }

    func testInProgressMatchIsTheOriginatorsLead() {
        let m = IMessageScreenshotStub.syntheticInProgressMatch()
        XCTAssertEqual(m.score(for: .one), 540)
        XCTAssertEqual(m.score(for: .two), 410)
        XCTAssertEqual(m.currentResponder, .two)
        XCTAssertFalse(m.isComplete)
    }

    func testTakeTurnMatchIsSeenFromSlotTwo() {
        let m = IMessageScreenshotStub.syntheticTakeTurnMatch()
        XCTAssertEqual(m.player2.displayName, "You")
        XCTAssertEqual(m.currentResponder, .two)
        XCTAssertEqual(m.answersGiven(by: .one), 4)
        XCTAssertEqual(m.answersGiven(by: .two), 3)
    }

    func testGameOverMatchIsAWin() {
        let m = IMessageScreenshotStub.syntheticGameOverMatch()
        XCTAssertEqual(m.outcome, .player1Won)
        XCTAssertEqual(m.score(for: .one), 980)
        XCTAssertEqual(m.score(for: .two), 660)
        XCTAssertTrue(m.isComplete)
    }

    func testStubMatchesSurviveTheBubbleCodec() {
        for m in [IMessageScreenshotStub.syntheticFreshMatch(), IMessageScreenshotStub.syntheticInProgressMatch(),
                  IMessageScreenshotStub.syntheticTakeTurnMatch(), IMessageScreenshotStub.syntheticGameOverMatch()] {
            XCTAssertEqual(MatchPayloadCodec.decode(MatchPayloadCodec.encode(m)), m)
        }
    }
}
