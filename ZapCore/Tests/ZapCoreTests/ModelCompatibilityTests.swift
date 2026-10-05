import XCTest
@testable import ZapCore

/// Backward-compatible decoding (in-flight Game Center / iMessage matches from
/// older builds), determinism golden values (a refactor that changes any of
/// these streams would desync matches already in flight), and card-grid edges.
final class ModelCompatibilityTests: XCTestCase {

    // MARK: - Helpers

    private func sampleMatch() -> Match {
        var m = Match(id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                      categoryID: "science", totalRounds: 3,
                      player1: Player(id: "p1", displayName: "Ada", avatarSymbol: "bolt", colorHex: "FFD400"),
                      player2: Player(id: "p2", displayName: "Bo", avatarSymbol: "star", colorHex: "1FB6FF"),
                      rangeSeed: 42, iMessageOriginatorId: "orig")
        m.recordAnswer(AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: 1, correct: true,
                                        secondsTaken: 2.5, pointsAwarded: 4, drawSeed: 99, drawnSlots: [0, 3]), by: .one)
        return m
    }

    /// Encode `value`, apply `edit` to the JSON object tree, decode as `T`.
    private func roundTrip<T: Codable>(_ value: T, as: T.Type, edit: (inout [String: Any]) -> Void) throws -> T {
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        edit(&obj)
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: obj))
    }

    // MARK: - Legacy payload decode

    func testLegacyMatchWithoutTotalRoundsOrOriginatorDecodesWithDefaults() throws {
        let decoded = try roundTrip(sampleMatch(), as: Match.self) { obj in
            obj.removeValue(forKey: "totalRounds")
            obj.removeValue(forKey: "iMessageOriginatorId")
        }
        XCTAssertEqual(decoded.totalRounds, 7, "Pre-totalRounds builds always played 7 rounds")
        XCTAssertNil(decoded.iMessageOriginatorId)
        XCTAssertEqual(decoded.categoryID, "science")
        XCTAssertEqual(decoded.rangeSeed, 42)
        XCTAssertEqual(decoded.score(for: .one), 4)
        XCTAssertEqual(decoded.currentResponder, .two)
    }

    func testMatchMissingRequiredFieldFailsToDecode() {
        XCTAssertThrowsError(try roundTrip(sampleMatch(), as: Match.self) { $0.removeValue(forKey: "rangeSeed") },
                             "Without the seed the question order can't be derived — must reject, not guess")
    }

    func testLegacyAnsweredQuestionWithoutDrawFieldsDecodes() throws {
        let a = AnsweredQuestion(questionID: UUID(), roundIndex: 2, chosenIndex: 0, correct: true,
                                 secondsTaken: 3, pointsAwarded: 150, drawSeed: 7, drawnSlots: [1])
        let decoded = try roundTrip(a, as: AnsweredQuestion.self) { obj in
            obj.removeValue(forKey: "drawSeed")
            obj.removeValue(forKey: "drawnSlots")
        }
        XCTAssertNil(decoded.drawSeed)
        XCTAssertEqual(decoded.drawnSlots, [])
        XCTAssertNil(decoded.drawOutcome)
        XCTAssertEqual(decoded.pointsAwarded, 150)
        XCTAssertEqual(decoded.roundIndex, 2)
    }

    func testAnsweredQuestionRoundTripsDrawAndReplaysOutcome() throws {
        let grid = CardGrid(seed: 0xCAFE)
        let safe = (0..<9).filter { !grid.cards[$0].isZap }
        let a = AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: 0, correct: true,
                                 secondsTaken: 1, pointsAwarded: 0, drawSeed: 0xCAFE, drawnSlots: Array(safe.prefix(2)))
        let decoded = try JSONDecoder().decode(AnsweredQuestion.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(decoded, a)
        XCTAssertEqual(decoded.drawOutcome?.pot, grid.cards[safe[0]].value + grid.cards[safe[1]].value)
        XCTAssertTrue(AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: -1, correct: false,
                                       secondsTaken: 15, pointsAwarded: 0).timedOut)
    }

    func testLegacyPlayerWithoutAvatarOrColorDecodes() throws {
        let p = try JSONDecoder().decode(Player.self, from: Data(#"{"id":"G:123","displayName":"Old Timer"}"#.utf8))
        XCTAssertEqual(p.id, "G:123")
        XCTAssertEqual(p.displayName, "Old Timer")
        XCTAssertEqual(p.avatarSymbol, "person.crop.circle.fill")
        XCTAssertEqual(p.colorHex, "FFD400")
    }

    func testStampDistinctColors() {
        var a = Player(id: "a", displayName: "A", colorHex: "000000")
        var b = Player(id: "b", displayName: "B", colorHex: "000000")
        Player.stampDistinctColors(p1: &a, p2: &b)
        XCTAssertEqual(a.colorHex, "FFD400")
        XCTAssertEqual(b.colorHex, "1FB6FF")
    }

    func testStatsSnapshotDecodesEmptyAndPartialSaves() throws {
        let empty = try JSONDecoder().decode(StatsSnapshot.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, StatsSnapshot())

        // An older save (pre press-your-luck) plus a field of the wrong type:
        // present fields must survive; the bad one falls back to its default.
        let partial = try JSONDecoder().decode(StatsSnapshot.self, from: Data(#"""
        {"matchesPlayed": 12, "wins": 5, "totalCorrect": 61, "categoriesPlayed": ["music","science"],
         "raceWins": "lots", "someFutureField": true}
        """#.utf8))
        XCTAssertEqual(partial.matchesPlayed, 12)
        XCTAssertEqual(partial.wins, 5)
        XCTAssertEqual(partial.totalCorrect, 61)
        XCTAssertEqual(partial.categoriesPlayed, ["music", "science"])
        XCTAssertEqual(partial.raceWins, 0)
        XCTAssertFalse(partial.everZapped)

        var full = StatsSnapshot()
        full.biggestRound = 11; full.everZapped = true; full.untouchableWin = true; full.soloHighScore = 20
        XCTAssertEqual(try JSONDecoder().decode(StatsSnapshot.self, from: JSONEncoder().encode(full)), full)
    }

    func testCardCompactCodable() throws {
        let cards: [Card] = [.zap, .points(1), .points(3)]
        let json = try JSONEncoder().encode(cards)
        XCTAssertEqual(String(decoding: json, as: UTF8.self), #"["z",1,3]"#)
        XCTAssertEqual(try JSONDecoder().decode([Card].self, from: json), cards)
        XCTAssertThrowsError(try JSONDecoder().decode([Card].self, from: Data(#"["x"]"#.utf8)))
        XCTAssertEqual(Card.zap.value, 0)
        XCTAssertTrue(Card.zap.isZap)
        XCTAssertFalse(Card.points(2).isZap)
    }

    // MARK: - Determinism golden values
    //
    // These pin the exact streams (computed by an independent splitmix64
    // implementation). If one changes, every in-flight match desyncs.

    func testSeededRNGGoldenStream() {
        var rng = SeededRNG(seed: 0xCAFE)
        XCTAssertEqual((0..<5).map { _ in rng.next() },
                       [0xb96ce19313d850aa, 0xc4627d63cdc4f4c5, 0x5ee1766b35273500, 0x80fff2f176883436, 0x35badd29ef8e9040])
        var zero = SeededRNG(seed: 0)
        XCTAssertEqual(zero.next(), 0x6e789e6aa1b965f4, "Seed 0 is remapped to the golden ratio constant")
    }

    func testGridSeedGoldenValuesAndRoundDistinctness() {
        XCTAssertEqual(Match.gridSeed(rangeSeed: 0xCAFE, round: 0), 0xc7e6a1b23d4f9a9f)
        XCTAssertEqual(Match.gridSeed(rangeSeed: 0xCAFE, round: 1), 0x8fcd43647a9e6a3c)
        XCTAssertEqual(Match.gridSeed(rangeSeed: 0xCAFE, round: 2), 0x57b3e516b7ed3bdd)
        let m = Match(categoryID: "c", player1: .localGuest, player2: .localChallenger, rangeSeed: 0xCAFE)
        XCTAssertEqual(m.gridSeed(round: 1), Match.gridSeed(rangeSeed: 0xCAFE, round: 1))
        for seed: UInt64 in [0, 1, 0xCAFE, .max] {
            let seeds = (0..<20).map { Match.gridSeed(rangeSeed: seed, round: $0) }
            XCTAssertEqual(Set(seeds).count, 20, "Every round of a match must get its own board")
        }
    }

    func testCardGridGoldenLayout() {
        XCTAssertEqual(CardGrid(seed: 0xCAFE).cards,
                       [.points(2), .points(1), .points(3), .points(2), .zap, .points(2), .points(3), .points(2), .zap])
    }

    func testQuestionOrderGoldenAndIndependentOfPackOrder() {
        let cat = TriviaCategory(id: "g", title: "G", symbol: "s", accentHex: "FFF")
        let qs = (1...10).map { i in
            Question(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", i))!,
                     categoryID: "g", prompt: "Q\(i)", answers: ["a", "b"], correctIndex: 0)
        }
        let forward = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        let reversed = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs.reversed())])
        let order = forward.questionOrder(categoryID: "g", seed: 0xC0FFEE).map(\.prompt)
        XCTAssertEqual(order, ["Q1", "Q6", "Q7", "Q9", "Q3", "Q10", "Q8", "Q4", "Q2", "Q5"])
        XCTAssertEqual(reversed.questionOrder(categoryID: "g", seed: 0xC0FFEE).map(\.prompt), order,
                       "Order must not depend on the pack JSON's question order")
    }

    func testStableSeed64IsFNV1aOfUUIDBytes() {
        // FNV-1a over 16 zero bytes, computed independently.
        XCTAssertEqual(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!.stableSeed64, 0x88201fb960ff6465)
        let u = UUID(uuidString: "634E67AA-F557-54E9-A295-5FD84DA283D2")!
        let b = u.uuid
        XCTAssertEqual(u.stableSeed64, fnv([b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7, b.8, b.9, b.10, b.11, b.12, b.13, b.14, b.15]))
    }

    private func fnv(_ bytes: [UInt8]) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        for x in bytes { h ^= UInt64(x); h = h &* 1099511628211 }
        return h
    }

    // MARK: - Card grid edges

    func testClearingEverySafeCardSetsClearedAndBanksTheSum() {
        let grid = CardGrid(seed: 0xCAFE)
        let safe = (0..<9).filter { !grid.cards[$0].isZap }
        XCTAssertEqual(safe.count, 7)
        let o = grid.outcome(drawn: safe)
        XCTAssertTrue(o.cleared)
        XCTAssertFalse(o.busted)
        XCTAssertEqual(o.streak, 7)
        XCTAssertEqual(o.pot, 2 + 1 + 3 + 2 + 2 + 3 + 2)
    }

    func testSixSafeCardsIsNotCleared() {
        let grid = CardGrid(seed: 0xCAFE)
        let safe = (0..<9).filter { !grid.cards[$0].isZap }
        XCTAssertFalse(grid.outcome(drawn: Array(safe.prefix(6))).cleared)
    }

    func testOutOfRangeSlotsAreIgnored() {
        let grid = CardGrid(seed: 0xCAFE)
        let o = grid.outcome(drawn: [-1, 9, 100, 0, 1])
        XCTAssertEqual(o.pot, 3)
        XCTAssertEqual(o.streak, 2)
        XCTAssertFalse(o.busted)
    }

    func testBustAfterBankingZerosThePotAndStopsWalking() {
        let grid = CardGrid(seed: 0xCAFE)
        let o = grid.outcome(drawn: [0, 1, 4, 2]) // 2, 1, Zap, (3 never counted)
        XCTAssertTrue(o.busted)
        XCTAssertEqual(o.pot, 0)
        XCTAssertEqual(o.streak, 2)
        XCTAssertFalse(o.cleared)
        XCTAssertEqual(grid.outcome(drawn: []), DrawOutcome(pot: 0, streak: 0, busted: false, cleared: false))
    }

    func testPointValuesAlwaysOneToThreeAcrossManySeeds() {
        var seen = Set<Int>()
        for seed in UInt64(0)..<500 {
            let g = CardGrid(seed: seed &* 0x9E37_79B9)
            XCTAssertEqual(g.cards.filter(\.isZap).count, 2)
            for c in g.cards where !c.isZap {
                XCTAssertTrue((1...3).contains(c.value), "seed \(seed): card value \(c.value)")
                seen.insert(c.value)
            }
        }
        XCTAssertEqual(seen, [1, 2, 3], "All three point values must actually occur")
    }

    // MARK: - Scoring + language extras

    func testScoringClampsNegativeAndOverWindowSeconds() {
        XCTAssertEqual(Scoring.points(correct: true, difficulty: .easy, secondsTaken: -5), 100 + 100)
        XCTAssertEqual(Scoring.points(correct: true, difficulty: .hard, secondsTaken: 999), 200)
        XCTAssertEqual(Scoring.points(correct: true, difficulty: .medium, secondsTaken: 7.5), 150 + 50)
        XCTAssertEqual(Scoring.points(correct: false, difficulty: .hard, secondsTaken: -1), 0)
    }

    func testContentLanguageExtraTags() {
        XCTAssertEqual(ContentLanguage.normalize("zh-HK"), "zh-hant")
        XCTAssertEqual(ContentLanguage.normalize("zh-MO"), "zh-hant")
        XCTAssertEqual(ContentLanguage.normalize("zh"), "zh-hans")
        XCTAssertEqual(ContentLanguage.normalize("pt-PT"), "pt-pt")
        XCTAssertEqual(ContentLanguage.normalize("pt"), "pt-br")
        XCTAssertEqual(ContentLanguage.normalize("en_GB"), "en")
        XCTAssertEqual(ContentLanguage.normalize("zh_Hant_TW"), "zh-hant")
        XCTAssertEqual(ContentLanguage.normalize(""), "")
        XCTAssertEqual(ContentLanguage.preferenceOrder(["de-AT", "de-DE", "pt-PT", "en-GB", "fr"]), ["de", "pt-pt", "en", "fr"])
        XCTAssertEqual(ContentLanguage.preferenceOrder([]), ["en"])
    }
}
