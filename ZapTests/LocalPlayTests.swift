import XCTest
import CryptoKit
import ZapCore
@testable import Zap

// MARK: - QuestionHistory

final class QuestionHistoryTests: XCTestCase {
    private var td: TestDefaults!
    override func setUp() { td = TestDefaults() }
    override func tearDown() { td.tearDown() }

    func testRecordsPerCategoryAndPersistsAcrossInstances() {
        let h = QuestionHistory(defaults: td.defaults)
        let a = [UUID(), UUID()], b = [UUID()]
        h.recordSeen(a, categoryID: "science", totalAvailable: 10)
        h.recordSeen(b, categoryID: "music", totalAvailable: 10)
        let reopened = QuestionHistory(defaults: td.defaults)
        XCTAssertEqual(reopened.seenIDs(for: "science"), Set(a))
        XCTAssertEqual(reopened.seenIDs(for: "music"), Set(b))
        XCTAssertEqual(reopened.seenIDs(for: "history"), [])
    }

    func testAccumulatesAndResetsWhenPoolIsExhausted() {
        let h = QuestionHistory(defaults: td.defaults)
        let pool = (0..<5).map { _ in UUID() }
        h.recordSeen(Array(pool[0..<3]), categoryID: "science", totalAvailable: 5)
        h.recordSeen(Array(pool[1..<4]), categoryID: "science", totalAvailable: 5) // overlap counts once
        XCTAssertEqual(h.seenIDs(for: "science").count, 4)
        h.recordSeen([pool[4]], categoryID: "science", totalAvailable: 5)
        XCTAssertEqual(h.seenIDs(for: "science"), [], "Seeing the whole pool starts a fresh cycle")
    }

    func testResetIsPerCategory() {
        let h = QuestionHistory(defaults: td.defaults)
        let keep = UUID()
        h.recordSeen([keep], categoryID: "music", totalAvailable: 10)
        h.recordSeen([UUID(), UUID()], categoryID: "science", totalAvailable: 2)
        XCTAssertEqual(h.seenIDs(for: "music"), [keep])
        XCTAssertEqual(h.seenIDs(for: "science"), [])
    }

    func testEmptyRecordIsNoOp() {
        let h = QuestionHistory(defaults: td.defaults)
        let id = UUID()
        h.recordSeen([id], categoryID: "science", totalAvailable: 10)
        h.recordSeen([], categoryID: "science", totalAvailable: 0)
        XCTAssertEqual(h.seenIDs(for: "science"), [id])
    }

    func testCorruptStoredDataLoadsAsEmptyAndRecovers() {
        td.defaults.set(Data("{ nope".utf8), forKey: "com.wemiller.zap.questionHistory.v1")
        let h = QuestionHistory(defaults: td.defaults)
        XCTAssertEqual(h.seenIDs(for: "science"), [])
        let id = UUID()
        h.recordSeen([id], categoryID: "science", totalAvailable: 10)
        XCTAssertEqual(h.seenIDs(for: "science"), [id])
    }

    func testInvalidUUIDStringsAreDropped() throws {
        let good = UUID()
        let raw = ["science": ["not-a-uuid", good.uuidString], "music": ["junk"]]
        td.defaults.set(try JSONEncoder().encode(raw), forKey: "com.wemiller.zap.questionHistory.v1")
        let h = QuestionHistory(defaults: td.defaults)
        XCTAssertEqual(h.seenIDs(for: "science"), [good])
        XCTAssertEqual(h.seenIDs(for: "music"), [])
    }
}

// MARK: - AchievementsManager persistence

@MainActor
final class AchievementsManagerTests: XCTestCase {
    private var td: TestDefaults!
    override func setUp() async throws { td = TestDefaults() }
    override func tearDown() async throws { td.tearDown() }

    func testCompletedMatchFoldsIntoPersistedStats() {
        let mgr = AchievementsManager(defaults: td.defaults)
        XCTAssertEqual(mgr.stats, StatsSnapshot())
        var m = Fixtures.match(rounds: 1)
        m.recordAnswer(Fixtures.answer(true, pts: 5), by: .one)
        m.recordAnswer(Fixtures.answer(false), by: .two)
        XCTAssertEqual(m.outcome, .player1Won)
        mgr.recordCompletedMatch(localSlot: .one, match: m, isVersus: true)
        XCTAssertEqual(mgr.stats.matchesPlayed, 1)
        XCTAssertEqual(mgr.stats.wins, 1)
        XCTAssertEqual(mgr.stats.raceWins, 1)

        // A fresh manager on the same store sees the saved stats and keeps folding.
        let reopened = AchievementsManager(defaults: td.defaults)
        XCTAssertEqual(reopened.stats, mgr.stats)
        reopened.recordCompletedMatch(localSlot: .two, match: m, isVersus: true)
        XCTAssertEqual(reopened.stats.matchesPlayed, 2)
        XCTAssertEqual(reopened.stats.wins, 1, "Slot two lost that match")
        XCTAssertEqual(AchievementsManager(defaults: td.defaults).stats.matchesPlayed, 2)
    }

    func testCorruptSaveStartsFromEmptyStats() {
        td.defaults.set(Data("💥".utf8), forKey: "zap.stats.v1")
        XCTAssertEqual(AchievementsManager(defaults: td.defaults).stats, StatsSnapshot())
    }

    func testOlderPartialSaveKeepsItsFields() {
        td.defaults.set(Data(#"{"matchesPlayed":40,"wins":12}"#.utf8), forKey: "zap.stats.v1")
        let mgr = AchievementsManager(defaults: td.defaults)
        XCTAssertEqual(mgr.stats.matchesPlayed, 40)
        XCTAssertEqual(mgr.stats.wins, 12)
    }
}

// MARK: - GameViewModel (solo + pass-and-play)

@MainActor
final class GameViewModelTests: XCTestCase {
    private var td: TestDefaults!
    private var history: QuestionHistory!
    private var achievements: AchievementsManager!
    private var scheduledDelays: [TimeInterval] = []

    override func setUp() async throws {
        td = TestDefaults()
        history = QuestionHistory(defaults: td.defaults)
        achievements = AchievementsManager(defaults: td.defaults)
        scheduledDelays = []
    }
    override func tearDown() async throws { td.tearDown() }

    private func makeVM(_ mode: GameMode, bank: QuestionBank = Fixtures.bank(), seed: UInt64 = 0xCAFE) -> GameViewModel {
        GameViewModel(config: GameConfig(categoryID: "science", mode: mode, totalRounds: 7, seed: seed),
                      bank: bank, history: history, achievements: achievements,
                      scheduleReveal: { [unowned self] delay, work in
                          self.scheduledDelays.append(delay)
                          work() // run the reveal immediately — no wall-clock waiting
                      })
    }

    private func answerWrong(_ vm: GameViewModel) {
        let q = vm.currentQuestion!
        vm.answer(index: (q.correctIndex + 1) % q.answers.count)
    }

    func testStartsAnsweringFirstQuestion() {
        let vm = makeVM(.solo)
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.questions.count, 7)
        XCTAssertEqual(vm.currentQuestion, vm.questions[0])
        XCTAssertEqual(vm.roundNumber, 1)
        XCTAssertEqual(vm.responderSlot, .one)
    }

    func testWrongAnswerRecordsZeroAndAdvances() {
        let vm = makeVM(.solo)
        let q0 = vm.currentQuestion!
        answerWrong(vm)
        XCTAssertEqual(scheduledDelays, [1.4], "Reveal holds for 1.4s before advancing")
        XCTAssertEqual(vm.phase, .answering)
        let recorded = vm.match.answersByPlayer[.one]!
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded[0].questionID, q0.id)
        XCTAssertFalse(recorded[0].correct)
        XCTAssertEqual(recorded[0].pointsAwarded, 0)
        XCTAssertNil(recorded[0].drawSeed)
        XCTAssertEqual(vm.currentQuestion, vm.questions[1])
    }

    func testCorrectAnswerEntersDrawOnTheRoundsGrid() {
        let vm = makeVM(.solo)
        answerWrong(vm) // round 0
        vm.answer(index: vm.currentQuestion!.correctIndex) // round 1
        guard case .drawing(let grid) = vm.phase else { return XCTFail("expected .drawing, got \(vm.phase)") }
        XCTAssertEqual(grid, CardGrid(seed: vm.match.gridSeed(round: 1)))
        XCTAssertEqual(vm.match.answersGiven(by: .one), 1, "Nothing is recorded until the draw locks or busts")
    }

    func testCompleteDrawRecordsPotSeedAndSlots() {
        let vm = makeVM(.solo)
        vm.answer(index: vm.currentQuestion!.correctIndex)
        guard case .drawing(let grid) = vm.phase else { return XCTFail("expected .drawing") }
        let safe = grid.cards.indices.filter { !grid.cards[$0].isZap }.prefix(2)
        let pot = safe.reduce(0) { $0 + grid.cards[$1].value }
        vm.completeDraw(slots: Array(safe), busted: false, pot: pot)
        let a = vm.match.answersByPlayer[.one]![0]
        XCTAssertTrue(a.correct)
        XCTAssertEqual(a.pointsAwarded, pot)
        XCTAssertEqual(a.drawSeed, grid.seed)
        XCTAssertEqual(a.drawnSlots, Array(safe))
        XCTAssertEqual(a.drawOutcome?.pot, pot, "The stored draw must replay to the same pot")
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.roundNumber, 2)
    }

    func testCompleteDrawOutsideDrawPhaseIsIgnored() {
        let vm = makeVM(.solo)
        vm.completeDraw(slots: [0], busted: false, pot: 3)
        XCTAssertEqual(vm.match.answersGiven(by: .one), 0)
        XCTAssertEqual(vm.phase, .answering)
    }

    func testSecondAnswerWhileRevealingIsIgnored() {
        let vm = GameViewModel(config: GameConfig(categoryID: "science", mode: .solo, seed: 1),
                               bank: Fixtures.bank(), history: history, achievements: achievements,
                               scheduleReveal: { _, _ in }) // reveal never completes
        vm.answer(index: 0)
        guard case .revealing = vm.phase else { return XCTFail("expected .revealing") }
        vm.answer(index: 1)
        guard case .revealing(let prelim) = vm.phase else { return XCTFail("expected .revealing") }
        XCTAssertEqual(prelim.chosenIndex, 0, "A double tap must not change the locked answer")
    }

    func testSoloFinishRecordsHistoryAndStatsOnce() {
        let vm = makeVM(.solo)
        var seen: [UUID] = []
        for _ in 0..<7 {
            seen.append(vm.currentQuestion!.id)
            vm.answer(index: vm.currentQuestion!.correctIndex)
            vm.completeDraw(slots: [], busted: false, pot: 2)
        }
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertEqual(Set(seen).count, 7, "Questions never repeat within a block")
        XCTAssertEqual(vm.match.outcome, .player1Won)
        XCTAssertEqual(vm.match.score(for: .one), 14)
        XCTAssertEqual(history.seenIDs(for: "science"), Set(vm.questions.map(\.id)))
        XCTAssertEqual(achievements.stats.matchesPlayed, 1)
        XCTAssertEqual(achievements.stats.soloHighScore, 14)
        XCTAssertEqual(achievements.stats.wins, 0, "Solo is not a versus win")
        XCTAssertEqual(achievements.stats.totalCorrect, 7)
    }

    func testSoloPrefersQuestionsNotSeenBefore() {
        let bank = Fixtures.bank(count: 20)
        let all = bank.questions(in: "science").map(\.id)
        let seenBefore = Array(all.prefix(13))
        history.recordSeen(seenBefore, categoryID: "science", totalAvailable: 20)
        let vm = makeVM(.solo, bank: bank)
        XCTAssertEqual(Set(vm.questions.map(\.id)), Set(all.dropFirst(13)), "The 7 unseen questions are dealt first")
    }

    func testPassAndPlayHandoffAndOutcome() {
        let vm = makeVM(.passAndPlay)
        // Player one: every answer wrong → 0.
        for _ in 0..<7 { answerWrong(vm) }
        XCTAssertEqual(vm.phase, .handoff(nextName: Player.shownName("Challenger")))
        XCTAssertEqual(vm.responderSlot, .two)
        XCTAssertEqual(vm.match.answersGiven(by: .one), 7)
        XCTAssertEqual(achievements.stats.matchesPlayed, 0, "Nothing recorded at the handoff")

        vm.continueAfterHandoff()
        XCTAssertEqual(vm.phase, .answering)
        XCTAssertEqual(vm.currentQuestion, vm.questions[0], "Player two answers the same questions from the top")
        // Player two: one correct round banking 1.
        vm.answer(index: vm.currentQuestion!.correctIndex)
        vm.completeDraw(slots: [], busted: false, pot: 1)
        for _ in 0..<6 { answerWrong(vm) }
        XCTAssertEqual(vm.phase, .finished)
        XCTAssertEqual(vm.match.score(for: .two), 1)
        XCTAssertEqual(vm.match.outcome, .player2Won)
        XCTAssertEqual(achievements.stats.matchesPlayed, 1)
        XCTAssertEqual(achievements.stats.wins, 0, "The device owner (slot one) lost")
    }

    func testPassAndPlayTie() {
        let vm = makeVM(.passAndPlay)
        for _ in 0..<7 { answerWrong(vm) }
        vm.continueAfterHandoff()
        for _ in 0..<7 { answerWrong(vm) }
        XCTAssertEqual(vm.match.outcome, .tied)
    }

    func testPassAndPlayPlayerOneWinCountsAsVersusWin() {
        let vm = makeVM(.passAndPlay)
        vm.answer(index: vm.currentQuestion!.correctIndex)
        vm.completeDraw(slots: [], busted: false, pot: 3)
        for _ in 0..<6 { answerWrong(vm) }
        vm.continueAfterHandoff()
        for _ in 0..<7 { answerWrong(vm) }
        XCTAssertEqual(vm.match.outcome, .player1Won)
        XCTAssertEqual(achievements.stats.wins, 1)
    }

    func testEmptyCategoryFinishesImmediately() {
        let vm = GameViewModel(config: GameConfig(categoryID: "missing", mode: .solo, seed: 1),
                               bank: Fixtures.bank(), history: history, achievements: achievements,
                               scheduleReveal: { _, work in work() })
        XCTAssertNil(vm.currentQuestion)
        XCTAssertEqual(vm.phase, .finished)
    }
}

// MARK: - AppModel

@MainActor
final class AppModelTests: XCTestCase {
    private var root: URL!
    private var td: TestDefaults!
    private let manifestURL = URL(string: "https://content.example.test/zap/manifest.json")!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ZapAppModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bundled"), withIntermediateDirectories: true)
        td = TestDefaults()
        StubURLProtocol.reset()
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        td.tearDown()
        StubURLProtocol.reset()
    }

    private func store() -> ContentStore {
        ContentStore(config: .init(manifestURL: manifestURL, bundledPacksDirectory: root.appendingPathComponent("bundled"),
                                   cacheDirectory: root.appendingPathComponent("cache"), preferredLanguages: ["en"]),
                     session: StubURLProtocol.session())
    }

    private func writeBundled(_ category: String) throws {
        try JSONEncoder().encode(Fixtures.pack(category)).write(to: root.appendingPathComponent("bundled/\(category).json"))
    }

    func testBootstrapLoadsOfflineThenKeepsItWhenRefreshFails() async throws {
        try writeBundled("science"); try writeBundled("music")
        StubURLProtocol.respond(manifestURL, status: 503, body: Data())
        let model = AppModel(store: store())
        XCTAssertFalse(model.contentReady)
        await model.bootstrap()
        XCTAssertTrue(model.contentReady)
        XCTAssertEqual(Set(model.bank.categories.map(\.id)), ["science", "music"])
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    func testBootstrapNeverSwapsInABankWithFewerCategories() async throws {
        try writeBundled("science"); try writeBundled("music")
        // While the refresh is in flight a pack disappears, so the bank refresh()
        // returns has fewer categories than the one already showing.
        let doomed = root.appendingPathComponent("bundled/music.json")
        StubURLProtocol.respond(manifestURL, status: 404, body: Data(),
                                onRequest: { try? FileManager.default.removeItem(at: doomed) })
        let model = AppModel(store: store())
        await model.bootstrap()
        XCTAssertEqual(Set(model.bank.categories.map(\.id)), ["science", "music"])
    }

    func testBootstrapSwapsInNewerContent() async throws {
        try writeBundled("science")
        let v2 = try JSONEncoder().encode(Fixtures.pack("science", version: 2, title: "Science v2"))
        let sha = v2.sha256Hex
        let manifest = ContentManifest(version: 2, generatedAt: "now", packs: [
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha, questionCount: 20)
        ])
        StubURLProtocol.respond(manifestURL, body: try JSONEncoder().encode(manifest))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/science.pack.json")!, body: v2)
        let model = AppModel(store: store())
        await model.bootstrap()
        XCTAssertEqual(model.bank.category("science")?.title, "Science v2")
    }

    func testEmptyContentIsNotReady() async {
        StubURLProtocol.respond(manifestURL, status: 404, body: Data())
        let model = AppModel(store: store())
        await model.bootstrap()
        XCTAssertFalse(model.contentReady)
        XCTAssertTrue(model.bank.isEmpty)
    }

    func testLaunchSceneRoutes() {
        let model = AppModel(store: store())
        model.bank = Fixtures.bank(["science"])
        let expectations: [(String, AppModel.Route)] = [
            ("category", .category(.solo)),
            ("game", .game(GameConfig(categoryID: "science", mode: .solo, seed: 0xCAFE))),
            ("online", .online),
            ("draw", .cardDraw),
            ("menu", .menu),
        ]
        for (scene, route) in expectations {
            td.defaults.set(scene, forKey: "zapScene")
            model.applyLaunchSceneIfNeeded(defaults: td.defaults)
            XCTAssertEqual(model.route, route, scene)
        }
        td.defaults.set("results", forKey: "zapScene")
        model.applyLaunchSceneIfNeeded(defaults: td.defaults)
        guard case .results(let m) = model.route else { return XCTFail("results scene") }
        XCTAssertEqual(m.categoryID, "science")

        model.route = .online
        td.defaults.set("bogus", forKey: "zapScene")
        model.applyLaunchSceneIfNeeded(defaults: td.defaults)
        XCTAssertEqual(model.route, .online, "Unknown scenes leave the route alone")
        td.defaults.removeObject(forKey: "zapScene")
        model.applyLaunchSceneIfNeeded(defaults: td.defaults)
        XCTAssertEqual(model.route, .online)
    }

    func testDemoResultMatch() {
        let m = AppModel.demoResultMatch(bank: QuestionBank(packs: []))
        XCTAssertEqual(m.categoryID, "general")
        XCTAssertEqual(m.outcome, .player1Won)
        XCTAssertEqual(m.score(for: .one), 14)
        XCTAssertEqual(m.score(for: .two), 9)
        XCTAssertEqual(m.answersGiven(by: .one), 7)
        XCTAssertNotEqual(m.player1.colorHex, m.player2.colorHex)
    }

    func testGameConfigLocalPlay() {
        XCTAssertTrue(GameConfig(categoryID: "c", mode: .solo).isLocalPlay)
        XCTAssertTrue(GameConfig(categoryID: "c", mode: .passAndPlay).isLocalPlay)
        XCTAssertEqual(GameConfig(categoryID: "c", mode: .solo).totalRounds, 7)
    }
}

private extension Data {
    var sha256Hex: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
