import XCTest
@testable import ZapCore

final class ZapCoreTests: XCTestCase {

    // MARK: - Seed determinism

    func testSeededShuffleIsDeterministic() {
        let input = Array(0..<50)
        var a = SeededRNG(seed: 0xDA9_CAFE)
        var b = SeededRNG(seed: 0xDA9_CAFE)
        XCTAssertEqual(input.seededShuffled(using: &a), input.seededShuffled(using: &b))
    }

    func testDifferentSeedsDiverge() {
        let input = Array(0..<50)
        var a = SeededRNG(seed: 1)
        var b = SeededRNG(seed: 2)
        XCTAssertNotEqual(input.seededShuffled(using: &a), input.seededShuffled(using: &b))
    }

    func testQuestionOrderIsIdenticalForSameSeed() {
        let bank = makeBank()
        let cat = bank.categories.first!.id
        let seed: UInt64 = 0xC0FFEE
        let orderA = bank.questionOrder(categoryID: cat, seed: seed).map(\.id)
        let orderB = bank.questionOrder(categoryID: cat, seed: seed).map(\.id)
        XCTAssertEqual(orderA, orderB, "Same category + seed must yield identical order on both clients")
        XCTAssertFalse(orderA.isEmpty)
    }

    func testMatchQuestionsAreDistinctWhenPackIsLargeEnough() {
        // Guards the "questions repeat" bug: a single player's match must draw
        // distinct questions when the pack has at least `count` of them.
        let cat = TriviaCategory(id: "big", title: "Big", symbol: "star", accentHex: "FFF")
        let qs = (0..<40).map {
            Question(categoryID: "big", prompt: "Q\($0)", answers: ["a", "b", "c", "d"], correctIndex: 0)
        }
        let bank = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        let drawn = bank.matchQuestions(categoryID: "big", seed: 123, count: 7)
        XCTAssertEqual(drawn.count, 7)
        XCTAssertEqual(Set(drawn.map(\.id)).count, 7, "All 7 match questions must be distinct — no repeats")
    }

    func testSoloProgressionNeverReplaysQuestionsEvenWhenWrong() {
        // Models exactly what the app's solo GameViewModel does: a single slot
        // (.one) answers in order, indexing questions by answersGiven(by: .one).
        // A WRONG answer must still advance — never re-show the same question.
        let cat = TriviaCategory(id: "g", title: "G", symbol: "star", accentHex: "FFF")
        let qs = (0..<40).map {
            Question(categoryID: "g", prompt: "Q\($0)", answers: ["right", "wrong"], correctIndex: 0)
        }
        let bank = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        var match = Match(categoryID: "g", totalRounds: 7,
                          player1: .localGuest, player2: .localGuest, rangeSeed: 555)
        let questions = bank.matchQuestions(categoryID: "g", seed: 555, count: 7)

        var seenPrompts: [String] = []
        for round in 0..<7 {
            let idx = match.answersGiven(by: .one)
            XCTAssertEqual(idx, round, "Active index must advance one per answer — no replay")
            let q = questions[idx]
            seenPrompts.append(q.prompt)
            // Answer WRONG on round 2 — must NOT re-show this question.
            let chosen = (round == 2) ? 1 : 0
            match.recordAnswer(
                AnsweredQuestion(questionID: q.id, roundIndex: idx, chosenIndex: chosen,
                                 correct: chosen == q.correctIndex, secondsTaken: 1, pointsAwarded: 0),
                by: .one)
        }
        XCTAssertEqual(Set(seenPrompts).count, 7, "Solo run must show 7 distinct questions")
    }

    func testExcludingPrioritizesFreshQuestionsFirst() {
        // Build a pool of 10 questions. Mark 8 of them as "recently seen".
        // The 2 fresh ones should appear in the first 2 slots of the result.
        let cat = TriviaCategory(id: "ex", title: "Ex", symbol: "star", accentHex: "FFF")
        let qs = (0..<10).map {
            Question(categoryID: "ex", prompt: "Q\($0)", answers: ["a", "b"], correctIndex: 0)
        }
        let bank = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        let drawn = bank.matchQuestions(categoryID: "ex", seed: 42, count: 10)
        // Mark all but the first two drawn as seen.
        let seenIDs = Set(drawn.dropFirst(2).map(\.id))
        let fresh = bank.matchQuestions(categoryID: "ex", seed: 99, count: 7, excluding: seenIDs)
        // The two unseen questions must appear in the first two slots.
        let unseenInResult = fresh.prefix(2).map(\.id)
        let freshIDs = Set(qs.map(\.id)).subtracting(seenIDs)
        XCTAssertEqual(Set(unseenInResult), freshIDs, "fresh questions must fill the leading slots")
        XCTAssertEqual(fresh.count, 7)
    }

    func testExcludingWithEmptySetBehavesNormally() {
        // Passing an empty set must be identical to calling without the parameter.
        let cat = TriviaCategory(id: "eq", title: "Eq", symbol: "star", accentHex: "FFF")
        let qs = (0..<20).map {
            Question(categoryID: "eq", prompt: "Q\($0)", answers: ["a", "b"], correctIndex: 0)
        }
        let bank = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        let withEmpty = bank.matchQuestions(categoryID: "eq", seed: 7, count: 7, excluding: [])
        let withoutParam = bank.matchQuestions(categoryID: "eq", seed: 7, count: 7)
        XCTAssertEqual(withEmpty.map(\.id), withoutParam.map(\.id))
    }

    func testExcludingAllQuestionsStillReturnsResults() {
        // If every question is in the seen set, fall back to the stale pool so
        // the match is still playable.
        let cat = TriviaCategory(id: "all", title: "All", symbol: "star", accentHex: "FFF")
        let qs = (0..<5).map {
            Question(categoryID: "all", prompt: "Q\($0)", answers: ["a", "b"], correctIndex: 0)
        }
        let bank = QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
        let allIDs = Set(qs.map(\.id))
        let result = bank.matchQuestions(categoryID: "all", seed: 1, count: 5, excluding: allIDs)
        XCTAssertEqual(result.count, 5, "must still return questions even when all are excluded")
    }

    func testMatchQuestionsWrapWhenPackTooSmall() {
        let bank = makeBank()
        let cat = bank.categories.first!.id
        let qs = bank.matchQuestions(categoryID: cat, seed: 7, count: 100)
        XCTAssertEqual(qs.count, 100, "Should wrap to fill the requested count even from a small pack")
    }

    // MARK: - Scoring

    func testCorrectInstantAnswerGetsFullBonus() {
        let pts = Scoring.points(correct: true, difficulty: .easy, secondsTaken: 0)
        XCTAssertEqual(pts, Difficulty.easy.basePoints + Scoring.maxSpeedBonus)
    }

    func testCorrectAtBuzzerGetsNoBonus() {
        let pts = Scoring.points(correct: true, difficulty: .hard, secondsTaken: Scoring.answerWindowSeconds)
        XCTAssertEqual(pts, Difficulty.hard.basePoints)
    }

    func testWrongAnswerScoresZero() {
        XCTAssertEqual(Scoring.points(correct: false, difficulty: .hard, secondsTaken: 0), 0)
    }

    // MARK: - Match flow

    func testMatchAlternatesAndResolvesWinner() {
        var match = Match(
            categoryID: "general",
            totalRounds: 2,
            player1: Player(id: "p1", displayName: "P1"),
            player2: Player(id: "p2", displayName: "P2"),
            rangeSeed: 42
        )
        XCTAssertEqual(match.currentResponder, .one)
        // P1 answers both correct fast, P2 answers both wrong.
        match.recordAnswer(answer(correct: true, pts: 200), by: .one)
        XCTAssertEqual(match.currentResponder, .two)
        match.recordAnswer(answer(correct: false, pts: 0), by: .two)
        XCTAssertEqual(match.currentResponder, .one)
        match.recordAnswer(answer(correct: true, pts: 180), by: .one)
        XCTAssertEqual(match.currentResponder, .two)
        XCTAssertFalse(match.isComplete)
        match.recordAnswer(answer(correct: false, pts: 0), by: .two)
        XCTAssertTrue(match.isComplete)
        XCTAssertEqual(match.outcome, .player1Won)
        XCTAssertEqual(match.score(for: .one), 380)
        XCTAssertEqual(match.score(for: .two), 0)
    }

    func testTieResolves() {
        var match = Match(categoryID: "general", totalRounds: 1,
                          player1: Player(id: "p1", displayName: "P1"),
                          player2: Player(id: "p2", displayName: "P2"))
        match.recordAnswer(answer(correct: true, pts: 100), by: .one)
        match.recordAnswer(answer(correct: true, pts: 100), by: .two)
        XCTAssertEqual(match.outcome, .tied)
    }

    func testLocalTurnOwnership() {
        let match = Match(categoryID: "general", totalRounds: 3,
                          player1: Player(id: "alice", displayName: "Alice"),
                          player2: Player(id: "bob", displayName: "Bob"))
        XCTAssertTrue(match.isLocalTurn(localPlayerId: "alice"))
        XCTAssertFalse(match.isLocalTurn(localPlayerId: "bob"))
        // Pass-and-play (unknown id) always controls locally.
        XCTAssertTrue(match.isLocalTurn(localPlayerId: "someone-else"))
    }

    func testTotalAnswersCounter() {
        var match = Match(categoryID: "general", totalRounds: 3,
                          player1: Player(id: "p1", displayName: "P1"),
                          player2: Player(id: "p2", displayName: "P2"))
        XCTAssertEqual(match.totalAnswers, 0)
        match.recordAnswer(answer(correct: true, pts: 100), by: .one)
        XCTAssertEqual(match.totalAnswers, 1)
    }

    // MARK: - Codable round-trips

    func testMatchRoundTrips() throws {
        var match = Match(categoryID: "science", totalRounds: 5,
                          player1: Player(id: "p1", displayName: "P1"),
                          player2: Player(id: "p2", displayName: "P2"),
                          rangeSeed: 99, iMessageOriginatorId: "origin-uuid")
        match.recordAnswer(answer(correct: true, pts: 150), by: .one)
        let data = try JSONEncoder().encode(match)
        let decoded = try JSONDecoder().decode(Match.self, from: data)
        XCTAssertEqual(match, decoded)
        XCTAssertEqual(decoded.iMessageOriginatorId, "origin-uuid")
    }

    func testManifestDecodes() throws {
        let json = """
        {"version":3,"generatedAt":"2026-06-04T00:00:00Z","packs":[
          {"categoryID":"general","version":2,"url":"general.pack.json","sha256":"abc","questionCount":12}
        ]}
        """.data(using: .utf8)!
        let manifest = try JSONDecoder().decode(ContentManifest.self, from: json)
        XCTAssertEqual(manifest.version, 3)
        XCTAssertEqual(manifest.packs.first?.categoryID, "general")
        XCTAssertEqual(manifest.packs.first?.version, 2)
    }

    // MARK: - Bundled content

    func testBundledPacksLoad() async {
        let store = ContentStore(config: .init(manifestURL: nil, bundledPacksDirectory: nil))
        let bank = await store.loadOfflineBank()
        XCTAssertFalse(bank.isEmpty, "ZapCore should ship a bundled content snapshot")
        XCTAssertGreaterThanOrEqual(bank.categories.count, 1)
        for cat in bank.categories {
            XCTAssertFalse(bank.questions(in: cat.id).isEmpty, "\(cat.id) should have questions")
        }
    }

    func testHigherVersionPackWinsOnMerge() {
        let cat = TriviaCategory(id: "x", title: "X", symbol: "star", accentHex: "FFF")
        let q1 = Question(categoryID: "x", prompt: "old", answers: ["a", "b"], correctIndex: 0)
        let q2 = Question(categoryID: "x", prompt: "new", answers: ["a", "b"], correctIndex: 0)
        let bank = QuestionBank(packs: [
            QuestionPack(category: cat, version: 1, questions: [q1]),
            QuestionPack(category: cat, version: 2, questions: [q2]),
        ])
        XCTAssertEqual(bank.questions(in: "x").first?.prompt, "new")
    }

    // MARK: - Localized packs

    func testContentLanguageNormalization() {
        XCTAssertEqual(ContentLanguage.normalize("de-DE"), "de")
        XCTAssertEqual(ContentLanguage.normalize("en-GB"), "en")
        XCTAssertEqual(ContentLanguage.normalize("zh-Hans-CN"), "zh-hans")
        XCTAssertEqual(ContentLanguage.normalize("zh-CN"), "zh-hans")
        XCTAssertEqual(ContentLanguage.normalize("zh-TW"), "zh-hant")
        XCTAssertEqual(ContentLanguage.normalize("pt-BR"), "pt-br")
        XCTAssertEqual(ContentLanguage.normalize("pt"), "pt-br")
        XCTAssertEqual(ContentLanguage.normalize("pt-PT"), "pt-pt")
        XCTAssertEqual(ContentLanguage.preferenceOrder(["de-DE", "en-US"]), ["de", "en"])
        XCTAssertEqual(ContentLanguage.preferenceOrder(["fr-CA"]), ["fr", "en"])
    }

    /// Language selection: the offline bank picks the preferred language's
    /// pack per category and falls back to English when a category has no
    /// translation.
    func testOfflineBankPicksPreferredLanguageAndFallsBackToEnglish() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zap-loc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let qid = UUID()
        func pack(_ cat: String, _ prompt: String, language: String? = nil) -> QuestionPack {
            QuestionPack(
                category: .init(id: cat, title: prompt, symbol: "star", accentHex: "FFF"),
                version: 1,
                questions: [Question(id: qid, categoryID: cat, prompt: prompt,
                                     answers: ["a", "b"], correctIndex: 0)],
                language: language
            )
        }
        let enc = JSONEncoder()
        try enc.encode(pack("general", "en prompt")).write(to: dir.appendingPathComponent("general.json"))
        try enc.encode(pack("general", "de prompt", language: "de")).write(to: dir.appendingPathComponent("general.de.json"))
        try enc.encode(pack("science", "en only")).write(to: dir.appendingPathComponent("science.json"))

        let german = ContentStore.offlineBank(bundledPacksDirectory: dir,
                                              cacheDirectory: dir.appendingPathComponent("none"),
                                              preferredLanguages: ["de-DE", "en"])
        XCTAssertEqual(german.questions(in: "general").first?.prompt, "de prompt")
        XCTAssertEqual(german.questions(in: "science").first?.prompt, "en only",
                       "untranslated categories must fall back to English")
        // Same ids in both languages keeps seeded match order device-agnostic.
        XCTAssertEqual(german.questions(in: "general").first?.id, qid)

        let english = ContentStore.offlineBank(bundledPacksDirectory: dir,
                                               cacheDirectory: dir.appendingPathComponent("none"),
                                               preferredLanguages: ["en-US"])
        XCTAssertEqual(english.questions(in: "general").first?.prompt, "en prompt")

        let french = ContentStore.offlineBank(bundledPacksDirectory: dir,
                                              cacheDirectory: dir.appendingPathComponent("none"),
                                              preferredLanguages: ["fr-FR"])
        XCTAssertEqual(french.questions(in: "general").first?.prompt, "en prompt",
                       "a language with no packs falls back to English")
    }

    func testManifestLocalizationsDecodeAndTolerateAbsence() throws {
        let json = """
        {"version":3,"generatedAt":"2026-06-04T00:00:00Z","packs":[
          {"categoryID":"general","version":2,"url":"general.pack.json","sha256":"abc","questionCount":12,
           "localizations":{"de":{"url":"general.de.pack.json","sha256":"def","questionCount":12,"translatedCount":10}}},
          {"categoryID":"science","version":1,"url":"science.pack.json","sha256":"aaa","questionCount":5}
        ]}
        """.data(using: .utf8)!
        let manifest = try JSONDecoder().decode(ContentManifest.self, from: json)
        XCTAssertEqual(manifest.packs[0].localizations?["de"]?.url, "general.de.pack.json")
        XCTAssertEqual(manifest.packs[0].localizations?["de"]?.translatedCount, 10)
        XCTAssertNil(manifest.packs[1].localizations)
    }

    // MARK: - Achievements

    func testVersusWinUnlocksExpectedAchievements() {
        var match = Match(categoryID: "science", totalRounds: 3,
                          player1: Player(id: "me", displayName: "Me"),
                          player2: Player(id: "op", displayName: "Op"))
        // Local (slot one) wins the trivia race every round; opponent all wrong.
        for r in 0..<3 {
            match.answersByPlayer[.one]?.append(
                AnsweredQuestion(questionID: UUID(), roundIndex: r, chosenIndex: 0, correct: true, secondsTaken: 1.0, pointsAwarded: 6))
            match.answersByPlayer[.two]?.append(
                AnsweredQuestion(questionID: UUID(), roundIndex: r, chosenIndex: 1, correct: false, secondsTaken: 5.0, pointsAwarded: 0))
        }
        match.outcome = .player1Won
        var stats = StatsSnapshot()
        // Untouchable win (no Zap) banking 6 in a round, flipping 3 safe cards.
        let play = MatchPlayResult(biggestRound: 6, longestLuckyStreak: 3, wasZapped: false, clearedBoard: false)
        let reports = AchievementEngine.evaluate(localSlot: .one, match: match, isVersus: true, play: play, stats: &stats)
        let ids = Set(reports.map(\.id))
        XCTAssertTrue(ids.contains(AchievementEngine.ID.firstWin))
        XCTAssertTrue(ids.contains(AchievementEngine.ID.untouchable))
        XCTAssertEqual(stats.wins, 1)
        XCTAssertEqual(stats.raceWins, 3, "won the race all 3 rounds")
        XCTAssertEqual(stats.totalCorrect, 3)
        XCTAssertEqual(stats.biggestRound, 6)
        XCTAssertTrue(stats.untouchableWin)
        XCTAssertFalse(stats.everZapped)
        // firstWin should be fully complete.
        XCTAssertEqual(reports.first { $0.id == AchievementEngine.ID.firstWin }?.percentComplete, 100)
    }

    func testSoloDoesNotCountAsVersusWin() {
        var match = Match(categoryID: "general", totalRounds: 2,
                          player1: .localGuest, player2: .localGuest)
        match.answersByPlayer[.one] = [
            AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: 0, correct: true, secondsTaken: 1, pointsAwarded: 100),
            AnsweredQuestion(questionID: UUID(), roundIndex: 1, chosenIndex: 1, correct: false, secondsTaken: 4, pointsAwarded: 0),
        ]
        match.outcome = .player1Won
        var stats = StatsSnapshot()
        _ = AchievementEngine.evaluate(localSlot: .one, match: match, isVersus: false, stats: &stats)
        XCTAssertEqual(stats.wins, 0, "Solo must not count as a versus win")
        XCTAssertEqual(stats.matchesPlayed, 1)
    }

    func testAnswerShuffleIsDeterministicAndVaried() {
        let q = Question(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                         categoryID: "bible", prompt: "?", answers: ["A", "B", "C", "D"], correctIndex: 0)
        // Deterministic: same seed → same result.
        XCTAssertEqual(q.shufflingAnswers(seed: 0xABC).answers, q.shufflingAnswers(seed: 0xABC).answers)
        // The correct answer is preserved (just relocated).
        let s = q.shufflingAnswers(seed: 0xABC)
        XCTAssertEqual(s.answers[s.correctIndex], "A")
        XCTAssertEqual(Set(s.answers), Set(["A", "B", "C", "D"]))
        // Across many seeds the correct answer lands in varied slots (not always 0).
        var slots = Set<Int>()
        for seed in UInt64(1)...60 { slots.insert(q.shufflingAnswers(seed: seed).correctIndex) }
        XCTAssertGreaterThan(slots.count, 1, "correct answer should not be stuck in one slot")
    }

    func testIncrementalPercent() {
        var stats = StatsSnapshot()
        stats.wins = 5
        let reports = AchievementEngine.reports(for: stats)
        XCTAssertEqual(reports.first { $0.id == AchievementEngine.ID.win10 }?.percentComplete, 50)
    }

    // MARK: - Card grid (press-your-luck)

    func testGridAlwaysHasNineCardsAndTwoZaps() {
        for seed in stride(from: UInt64(1), through: 50, by: 1) {
            let grid = CardGrid(seed: seed)
            XCTAssertEqual(grid.cards.count, 9)
            XCTAssertEqual(grid.cards.filter(\.isZap).count, 2, "exactly two Zaps, seed \(seed)")
            XCTAssertEqual(grid.cards.filter { !$0.isZap }.count, 7)
            for c in grid.cards where !c.isZap { XCTAssertTrue((1...3).contains(c.value)) }
        }
    }

    func testGridIsDeterministicForSeed() {
        XCTAssertEqual(CardGrid(seed: 0xABCDEF).cards, CardGrid(seed: 0xABCDEF).cards)
    }

    func testDrawOutcomeBanksUntilZap() {
        let grid = CardGrid(seed: 7)
        // Flip safe slots, then a Zap → busts to zero.
        let safe = (0..<9).filter { !grid.card(at: $0).isZap }
        let zap = (0..<9).first { grid.card(at: $0).isZap }!
        let lockEarly = grid.outcome(drawn: Array(safe.prefix(2)))
        XCTAssertEqual(lockEarly.pot, grid.card(at: safe[0]).value + grid.card(at: safe[1]).value)
        XCTAssertEqual(lockEarly.streak, 2)
        XCTAssertFalse(lockEarly.busted)
        let busted = grid.outcome(drawn: [safe[0], zap, safe[1]])
        XCTAssertEqual(busted.pot, 0, "a Zap busts the round")
        XCTAssertTrue(busted.busted)
        let cleared = grid.outcome(drawn: safe)
        XCTAssertTrue(cleared.cleared)
        XCTAssertEqual(cleared.streak, 7)
    }

    func testEvaluateReadsCardStatsFromAnswers() {
        var match = Match(categoryID: "general", totalRounds: 2,
                          player1: Player(id: "me", displayName: "Me"),
                          player2: Player(id: "op", displayName: "Op"))
        let seed = match.gridSeed(round: 0)
        let grid = CardGrid(seed: seed)
        let zap = (0..<9).first { grid.card(at: $0).isZap }!
        let safe = (0..<9).filter { !grid.card(at: $0).isZap }
        // Round 0: bank 3 safe cards (no zap). Round 1: bust on a zap.
        match.answersByPlayer[.one] = [
            AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: 0, correct: true,
                             secondsTaken: 1, pointsAwarded: grid.outcome(drawn: Array(safe.prefix(3))).pot,
                             drawSeed: seed, drawnSlots: Array(safe.prefix(3))),
            AnsweredQuestion(questionID: UUID(), roundIndex: 1, chosenIndex: 0, correct: true,
                             secondsTaken: 1, pointsAwarded: 0,
                             drawSeed: match.gridSeed(round: 1),
                             drawnSlots: [ (0..<9).first { CardGrid(seed: match.gridSeed(round: 1)).card(at: $0).isZap }! ]),
        ]
        let result = AchievementEngine.playResult(answers: match.answersByPlayer[.one]!)
        XCTAssertTrue(result.wasZapped, "round 1 busted on a Zap")
        XCTAssertEqual(result.longestLuckyStreak, 3, "round 0 flipped 3 safe cards")
        XCTAssertGreaterThanOrEqual(result.biggestRound, 3)
    }

    func testRealtimeMessageRoundTrips() {
        let msgs: [RealtimeMessage] = [
            .config(categoryID: "music", seed: 0xABCDEF, totalRounds: 7),
            .answer(round: 3, correct: true, points: 180, seconds: 2.4),
            .rematch, .hello(name: "Zoe", category: "music", chose: true),
        ]
        for m in msgs {
            XCTAssertEqual(RealtimeMessage.decode(m.encoded()), m)
        }
    }

    // MARK: - Helpers

    private func answer(correct: Bool, pts: Int) -> AnsweredQuestion {
        AnsweredQuestion(questionID: UUID(), roundIndex: 0, chosenIndex: correct ? 0 : 1,
                         correct: correct, secondsTaken: 1.0, pointsAwarded: pts)
    }

    private func makeBank() -> QuestionBank {
        let cat = TriviaCategory(id: "general", title: "General", symbol: "lightbulb", accentHex: "FFD400")
        let qs = (0..<8).map {
            Question(categoryID: "general", prompt: "Q\($0)", answers: ["a", "b", "c", "d"], correctIndex: 0)
        }
        return QuestionBank(packs: [QuestionPack(category: cat, version: 1, questions: qs)])
    }
}
