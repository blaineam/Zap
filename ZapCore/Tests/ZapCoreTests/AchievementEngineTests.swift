import XCTest
@testable import ZapCore

final class AchievementEngineTests: XCTestCase {

    private func ans(_ correct: Bool, _ secs: Double = 2, pts: Int = 0, draw: (UInt64, [Int])? = nil) -> AnsweredQuestion {
        AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: correct ? 0 : 1, correct: correct,
                         secondsTaken: secs, pointsAwarded: pts, drawSeed: draw?.0, drawnSlots: draw?.1 ?? [])
    }

    private func match(one: [AnsweredQuestion], two: [AnsweredQuestion], rounds: Int? = nil,
                       category: String = "science") -> Match {
        var m = Match(categoryID: category, totalRounds: rounds ?? max(one.count, two.count, 1),
                      player1: Player(id: "a", displayName: "A"), player2: Player(id: "b", displayName: "B"), rangeSeed: 1)
        m.answersByPlayer = [.one: one, .two: two]
        return m
    }

    private func pct(_ reports: [AchievementReport], _ id: String) -> Double? {
        reports.first { $0.id == id }?.percentComplete
    }

    // MARK: - raceWins

    func testRaceWinsCountsCorrectAndFasterOnly() {
        let m = match(one: [ans(true, 1), ans(true, 5), ans(false, 1), ans(true, 3), ans(true, 2)],
                      two: [ans(true, 2), ans(true, 4), ans(true, 9), ans(false, 1)])
        // r0 faster ✓, r1 slower ✗, r2 wrong ✗, r3 opp wrong ✓, r4 opp missing ✓
        XCTAssertEqual(AchievementEngine.raceWins(localSlot: .one, match: m), 3)
        // From the other side: r0 ✗ (slower), r1 ✓ faster, r2 ✓ (opp wrong), r3 wrong ✗
        XCTAssertEqual(AchievementEngine.raceWins(localSlot: .two, match: m), 2)
    }

    func testExactTimeTieIsNotARaceWinForEitherSide() {
        let m = match(one: [ans(true, 2)], two: [ans(true, 2)])
        XCTAssertEqual(AchievementEngine.raceWins(localSlot: .one, match: m), 0)
        XCTAssertEqual(AchievementEngine.raceWins(localSlot: .two, match: m), 0)
    }

    // MARK: - comeback vs untouchable

    func testWinAfterBeingZappedIsComebackNotUntouchable() {
        let zapDraw: (UInt64, [Int]) = (0xCAFE, [0, 4]) // slot 4 is a Zap for this seed
        var m = match(one: [ans(true, 1, pts: 3, draw: (0xCAFE, [0, 1])), ans(true, 1, pts: 0, draw: zapDraw)],
                      two: [ans(false), ans(false)])
        m.outcome = .player1Won
        var stats = StatsSnapshot()
        let r = AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: true, stats: &stats)
        XCTAssertTrue(stats.comebackWin)
        XCTAssertFalse(stats.untouchableWin)
        XCTAssertTrue(stats.everZapped)
        XCTAssertEqual(pct(r, AchievementEngine.ID.comeback), 100)
        XCTAssertNil(pct(r, AchievementEngine.ID.untouchable))
        XCTAssertEqual(pct(r, AchievementEngine.ID.zapped), 100)
    }

    func testWinWithoutZapIsUntouchable() {
        var m = match(one: [ans(true, 1, pts: 3, draw: (0xCAFE, [0, 1]))], two: [ans(false)])
        m.outcome = .player1Won
        var stats = StatsSnapshot()
        let r = AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: true, stats: &stats)
        XCTAssertTrue(stats.untouchableWin)
        XCTAssertFalse(stats.comebackWin)
        XCTAssertEqual(pct(r, AchievementEngine.ID.untouchable), 100)
        XCTAssertEqual(stats.biggestRound, 3)
    }

    func testLossNeverAwardsComebackOrUntouchable() {
        var m = match(one: [ans(true, 1, pts: 3, draw: (0xCAFE, [0, 1]))], two: [ans(true, 1, pts: 5)])
        m.outcome = .player2Won
        var stats = StatsSnapshot()
        AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: true, stats: &stats)
        XCTAssertFalse(stats.untouchableWin)
        XCTAssertFalse(stats.comebackWin)
        XCTAssertEqual(stats.wins, 0)
        XCTAssertEqual(stats.matchesPlayed, 1)
    }

    func testPlayer2WinCountsForSlotTwoOnly() {
        var m = match(one: [ans(false)], two: [ans(true, pts: 2)])
        m.outcome = .player2Won
        var s1 = StatsSnapshot(), s2 = StatsSnapshot()
        AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: true, stats: &s1)
        AchievementEngine.evaluate(localSlot: .two, match: m, isVersus: true, stats: &s2)
        XCTAssertEqual(s1.wins, 0)
        XCTAssertEqual(s2.wins, 1)
        XCTAssertEqual(s2.raceWins, 1)
    }

    func testTieIsNotAWin() {
        var m = match(one: [ans(true, pts: 2)], two: [ans(true, pts: 2)])
        m.outcome = .tied
        var s = StatsSnapshot()
        AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: true, stats: &s)
        XCTAssertEqual(s.wins, 0)
        XCTAssertFalse(s.untouchableWin)
    }

    // MARK: - thresholds

    func testHighRollerThresholdIsNine() {
        var s = StatsSnapshot()
        s.biggestRound = 8
        XCTAssertNil(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.highRoller))
        s.biggestRound = 9
        XCTAssertEqual(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.highRoller), 100)
    }

    func testLiveWireThresholdIsFive() {
        var s = StatsSnapshot()
        s.longestLuckyStreak = 4
        XCTAssertNil(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.liveWire))
        s.longestLuckyStreak = 5
        XCTAssertEqual(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.liveWire), 100)
    }

    /// Category Master is "Play all 27 categories." — pinned so adding a
    /// category to the bundled snapshot is a deliberate change (update the copy
    /// in the catalogue, AppStore/gamecenter.json and App Store Connect).
    func testCategoryMasterRequiresAll27ShippedCategories() {
        XCTAssertEqual(AchievementEngine.totalCategories, 27)
        let master = AchievementEngine.catalogue.first { $0.id == AchievementEngine.ID.master }
        XCTAssertEqual(master?.detail, "Play all 27 categories.")
        XCTAssertEqual(master?.target, 27)
        // The required set is exactly the categories the bundled bank serves.
        let bank = ContentStore.offlineBank(bundledPacksDirectory: nil,
                                            cacheDirectory: FileManager.default.temporaryDirectory
                                                .appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(AchievementEngine.masterCategoryIDs, Set(bank.categories.map(\.id)))
    }

    func testCategoryMasterNeedsEveryCategoryNotAny21() {
        let all = AchievementEngine.masterCategoryIDs.sorted()
        var s = StatsSnapshot()
        // The old rule unlocked at any 21; that's now 21/27 progress, not done.
        s.categoriesPlayed = Set(all.prefix(21))
        XCTAssertEqual(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.master)!, 21.0 / 27 * 100, accuracy: 0.0001)
        // Unknown / legacy ids never count toward the total.
        s.categoriesPlayed = Set(all.dropLast()).union((0..<10).map { "legacy\($0)" })
        XCTAssertLessThan(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.master)!, 100)
        s.categoriesPlayed.insert(all.last!)
        XCTAssertEqual(pct(AchievementEngine.reports(for: s), AchievementEngine.ID.master), 100)
    }

    func testBundledCategoryIDsMissingDirectoryIsEmpty() {
        XCTAssertEqual(AchievementEngine.bundledCategoryIDs(in: nil), [])
        XCTAssertEqual(AchievementEngine.bundledCategoryIDs(in: URL(fileURLWithPath: "/nonexistent-\(UUID())")), [])
    }

    func testIncrementalPercentsAreCappedAt100() {
        var s = StatsSnapshot()
        s.totalCorrect = 1234
        s.wins = 30
        s.raceWins = 5
        let r = AchievementEngine.reports(for: s)
        XCTAssertEqual(pct(r, AchievementEngine.ID.brainiac), 100)
        XCTAssertEqual(pct(r, AchievementEngine.ID.win10), 100)
        XCTAssertEqual(pct(r, AchievementEngine.ID.win25), 100)
        XCTAssertEqual(pct(r, AchievementEngine.ID.quickDraw), 20)
        XCTAssertEqual(pct(r, AchievementEngine.ID.firstWin), 100)
    }

    func testEmptyStatsReportNothing() {
        XCTAssertEqual(AchievementEngine.reports(for: StatsSnapshot()), [])
    }

    func testClearedBoardFromStoredDraw() {
        let grid = CardGrid(seed: 0xCAFE)
        let safe = (0..<9).filter { !grid.cards[$0].isZap }
        let m = match(one: [ans(true, pts: 15, draw: (0xCAFE, safe))], two: [])
        var s = StatsSnapshot()
        let r = AchievementEngine.evaluate(localSlot: .one, match: m, isVersus: false, stats: &s)
        XCTAssertTrue(s.clearedBoard)
        XCTAssertEqual(s.longestLuckyStreak, 7)
        XCTAssertEqual(s.biggestRound, 15)
        XCTAssertEqual(s.soloHighScore, 15)
        XCTAssertEqual(pct(r, AchievementEngine.ID.cleanBoard), 100)
        XCTAssertEqual(pct(r, AchievementEngine.ID.highRoller), 100)
        XCTAssertEqual(pct(r, AchievementEngine.ID.liveWire), 100)
    }

    func testStatsAccumulateAcrossMatchesAndKeepMaxima() {
        var s = StatsSnapshot()
        var m1 = match(one: [ans(true, pts: 5)], two: [ans(false)], category: "music"); m1.outcome = .player1Won
        var m2 = match(one: [ans(true, pts: 1), ans(true, pts: 1)], two: [ans(true, 9), ans(true, 9)], category: "science")
        m2.outcome = .player1Won
        AchievementEngine.evaluate(localSlot: .one, match: m1, isVersus: true,
                                   play: MatchPlayResult(biggestRound: 7), stats: &s)
        AchievementEngine.evaluate(localSlot: .one, match: m2, isVersus: true,
                                   play: MatchPlayResult(biggestRound: 2), stats: &s)
        XCTAssertEqual(s.matchesPlayed, 2)
        XCTAssertEqual(s.wins, 2)
        XCTAssertEqual(s.totalCorrect, 3)
        XCTAssertEqual(s.raceWins, 3)
        XCTAssertEqual(s.categoriesPlayed, ["music", "science"])
        XCTAssertEqual(s.biggestRound, 7, "Max is kept, not overwritten by a smaller later round")
        XCTAssertEqual(s.soloHighScore, 0, "Versus games don't set the solo high score")
    }

    func testSoloHighScoreKeepsBest() {
        var s = StatsSnapshot()
        AchievementEngine.evaluate(localSlot: .one, match: match(one: [ans(true, pts: 12)], two: []), isVersus: false, stats: &s)
        AchievementEngine.evaluate(localSlot: .one, match: match(one: [ans(true, pts: 4)], two: []), isVersus: false, stats: &s)
        XCTAssertEqual(s.soloHighScore, 12)
        XCTAssertEqual(s.raceWins, 0)
    }

    func testMatchPlayResultMerged() {
        let a = MatchPlayResult(biggestRound: 4, longestLuckyStreak: 6, wasZapped: true, clearedBoard: false)
        let b = MatchPlayResult(biggestRound: 9, longestLuckyStreak: 2, wasZapped: false, clearedBoard: true)
        XCTAssertEqual(a.merged(with: b), MatchPlayResult(biggestRound: 9, longestLuckyStreak: 6, wasZapped: true, clearedBoard: true))
        XCTAssertEqual(a.merged(with: b), b.merged(with: a))
        XCTAssertEqual(MatchPlayResult().merged(with: MatchPlayResult()), MatchPlayResult())
    }

    // MARK: - Catalogue

    func testCatalogueIdsAreUniqueAndCoverEveryReportedID() {
        let ids = AchievementEngine.catalogue.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.count, 12)
        // Max out every stat: every reported id must exist in the catalogue.
        var s = StatsSnapshot()
        s.wins = 99; s.raceWins = 99; s.totalCorrect = 999; s.biggestRound = 20; s.longestLuckyStreak = 7
        s.clearedBoard = true; s.everZapped = true; s.comebackWin = true; s.untouchableWin = true
        s.categoriesPlayed = AchievementEngine.masterCategoryIDs
        let reported = AchievementEngine.reports(for: s)
        XCTAssertEqual(Set(reported.map(\.id)), Set(ids))
        XCTAssertTrue(reported.allSatisfy { $0.percentComplete == 100 })
        for a in AchievementEngine.catalogue where a.isIncremental { XCTAssertGreaterThan(a.target, 1, a.id) }
    }

    func testCatalogueMatchesAppStoreGameCenterJSON() throws {
        // ZapCore/Tests/ZapCoreTests/<file> → repo root is four levels up.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("AppStore/gamecenter.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("AppStore/gamecenter.json not reachable from \(#filePath)")
        }
        struct GC: Decodable { struct Item: Decodable { let id: String; let description: String? }; let achievements: [Item]; let leaderboards: [Item] }
        let gc = try JSONDecoder().decode(GC.self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(gc.achievements.map(\.id)), Set(AchievementEngine.catalogue.map(\.id)),
                       "Achievement ids must match App Store Connect exactly")
        let master = AchievementEngine.catalogue.first { $0.id == AchievementEngine.ID.master }
        XCTAssertEqual(gc.achievements.first { $0.id == AchievementEngine.ID.master }?.description, master?.detail,
                       "Category Master copy must match the in-app catalogue (and App Store Connect)")
        let lb = AchievementEngine.Leaderboard.self
        XCTAssertEqual(Set(gc.leaderboards.map(\.id)), [lb.wins, lb.soloHigh, lb.bigRound, lb.luckyStreak])
    }
}
