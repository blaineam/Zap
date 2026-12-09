import XCTest
import CryptoKit
@testable import ZapCore

/// Regression tests for the 2026-12 security audit: hostile content host,
/// hostile iMessage / Game Center / relay peers.
final class SecurityHardeningTests: XCTestCase {

    private var root: URL!
    private var cacheDir: URL!
    private let manifestURL = URL(string: "https://content.example.test/zap/manifest.json")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ZapSec-\(UUID().uuidString)")
        cacheDir = root.appendingPathComponent("cache")
        let bundled = root.appendingPathComponent("bundled")
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        StubURLProtocol.reset()
    }
    override func tearDownWithError() throws {
        StubURLProtocol.reset()
        try? FileManager.default.removeItem(at: root)
    }

    private func pack(_ id: String) -> QuestionPack {
        QuestionPack(category: TriviaCategory(id: id, title: "T", symbol: "star", accentHex: "FFD400"), version: 2,
                     questions: [Question(categoryID: id, prompt: "q", answers: ["a", "b"], correctIndex: 0)])
    }
    private func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    private func store() -> ContentStore {
        ContentStore(config: .init(manifestURL: manifestURL, bundledPacksDirectory: root.appendingPathComponent("bundled"),
                                   cacheDirectory: cacheDir, preferredLanguages: ["en"]),
                     session: StubURLProtocol.session())
    }
    private func serve(_ refs: [ContentManifest.PackRef]) throws {
        StubURLProtocol.respond(manifestURL, body: try JSONEncoder().encode(
            ContentManifest(version: 1, generatedAt: "x", packs: refs)))
    }

    func testCleartextPackURLIsNeverFetched() async throws {
        let d = try JSONEncoder().encode(pack("science"))
        let http = URL(string: "http://evil.example.test/science.pack.json")!
        StubURLProtocol.respond(http, body: d)
        try serve([.init(categoryID: "science", version: 2, url: http.absoluteString, sha256: sha(d), questionCount: 1)])
        _ = await store().refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    func testNonHTTPSchemesAreRefused() async throws {
        let d = try JSONEncoder().encode(pack("science"))
        try serve([.init(categoryID: "science", version: 2, url: "file:///etc/hosts", sha256: sha(d), questionCount: 1),
                   .init(categoryID: "music", version: 2, url: "data:text/plain,x", sha256: sha(d), questionCount: 1)])
        _ = await store().refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    func testPathTraversalCategoryIDNeverWritesOutsideCache() async throws {
        let evil = "../../escaped"
        let d = try JSONEncoder().encode(pack(evil))
        let url = URL(string: "https://content.example.test/zap/p.json")!
        StubURLProtocol.respond(url, body: d)
        try serve([.init(categoryID: evil, version: 2, url: "p.json", sha256: sha(d), questionCount: 1)])
        _ = await store().refresh()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escaped.json").path))
        XCTAssertFalse(StubURLProtocol.requestedURLs.contains(url))
    }

    func testOversizedPackIsRejected() async throws {
        let big = Data(repeating: 0x20, count: ContentStore.maxPackBytes + 1)
        let url = URL(string: "https://content.example.test/zap/big.json")!
        StubURLProtocol.respond(url, body: big)
        try serve([.init(categoryID: "science", version: 2, url: "big.json", sha256: sha(big), questionCount: 1)])
        _ = await store().refresh()
        let cached = try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path).filter { $0.hasSuffix(".json") }
        XCTAssertTrue((cached ?? []).isEmpty)
    }

    func testSafeIdentifier() {
        XCTAssertTrue(ContentStore.isSafeIdentifier("general"))
        XCTAssertTrue(ContentStore.isSafeIdentifier("zh-hans"))
        for bad in ["", "..", "a/b", "A", "a.b", "a b", String(repeating: "a", count: 65)] {
            XCTAssertFalse(ContentStore.isSafeIdentifier(bad), bad)
        }
    }

    // MARK: - Peer-supplied match data

    /// `answersByPlayer` is keyed by an enum, so Codable writes it as a flat
    /// `[key, value, key, value]` array (NOT a JSON object) — the fixture must
    /// match that wire shape or every decode in these tests fails for the wrong reason.
    private func matchJSON(rounds: Int, points: Int = 100, slots: [Int] = [], name: String = "A") -> Data {
        let json = """
        {"id":"\(UUID().uuidString)","categoryID":"science","rangeSeed":1,"totalRounds":\(rounds),
         "player1":{"id":"p1","displayName":"\(name)"},"player2":{"id":"p2","displayName":"B"},
         "currentResponder":"one","outcome":"inProgress",
         "answersByPlayer":["one",[{"questionID":"\(UUID().uuidString)","roundIndex":0,"chosenIndex":0,"correct":true,
            "secondsTaken":1.0,"pointsAwarded":\(points),"drawnSlots":\(slots)}],"two",[]]}
        """
        return Data(json.utf8)
    }

    func testHostileRoundCountsFailClosed() {
        for rounds in [0, -1, MatchLimits.maxRounds + 1, Int.max] {
            XCTAssertNil(try? JSONDecoder().decode(Match.self, from: matchJSON(rounds: rounds)), "\(rounds)")
        }
        XCTAssertNotNil(try? JSONDecoder().decode(Match.self, from: matchJSON(rounds: 7)))
    }

    func testHostilePointsAndSlotsFailClosed() {
        XCTAssertNil(try? JSONDecoder().decode(Match.self, from: matchJSON(rounds: 7, points: Int.max)))
        XCTAssertNil(try? JSONDecoder().decode(Match.self, from: matchJSON(rounds: 7, points: -5)))
        XCTAssertNil(try? JSONDecoder().decode(Match.self, from: matchJSON(rounds: 7, slots: Array(0..<50))))
    }

    func testLongDisplayNameIsTruncated() throws {
        let m = try JSONDecoder().decode(Match.self, from: matchJSON(rounds: 7, name: String(repeating: "W", count: 5_000)))
        XCTAssertEqual(m.player1.displayName.count, MatchLimits.maxDisplayNameLength)
    }

    func testMatchQuestionsToleratesHostileCounts() {
        let bank = QuestionBank(packs: [pack("science")])
        XCTAssertTrue(bank.matchQuestions(categoryID: "science", seed: 1, count: -3).isEmpty)
        XCTAssertEqual(bank.matchQuestions(categoryID: "science", seed: 1, count: Int.max).count, 1_000)
    }

    func testCardGridOutOfRangeSlotDoesNotTrap() {
        let grid = CardGrid(seed: 1)
        XCTAssertEqual(grid.card(at: -1), .points(0))
        XCTAssertEqual(grid.card(at: 999), .points(0))
    }

    // MARK: - Second-pass additions

    func testPackSelfDeclaredVersionMustMatchManifest() async throws {
        // A pack that claims a huge version would outrank every future update.
        let poisoned = QuestionPack(category: pack("science").category, version: Int.max,
                                    questions: pack("science").questions)
        let d = try JSONEncoder().encode(poisoned)
        let url = URL(string: "https://content.example.test/zap/p.json")!
        StubURLProtocol.respond(url, body: d)
        try serve([.init(categoryID: "science", version: 2, url: "p.json", sha256: sha(d), questionCount: 1)])
        _ = await store().refresh()
        let cached = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path).filter { $0.hasSuffix(".json") }) ?? []
        XCTAssertTrue(cached.isEmpty)
    }

    func testAbsurdManifestVersionIsNeverFetched() async throws {
        let huge = QuestionPack(category: pack("science").category, version: ContentStore.maxPackVersion + 1,
                                questions: pack("science").questions)
        let d = try JSONEncoder().encode(huge)
        let url = URL(string: "https://content.example.test/zap/p.json")!
        StubURLProtocol.respond(url, body: d)
        try serve([.init(categoryID: "science", version: ContentStore.maxPackVersion + 1, url: "p.json",
                         sha256: sha(d), questionCount: 1)])
        _ = await store().refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    func testPackWithNoPlayableQuestionsIsRejected() async throws {
        let empty = QuestionPack(category: pack("science").category, version: 2, questions: [])
        let d = try JSONEncoder().encode(empty)
        let url = URL(string: "https://content.example.test/zap/p.json")!
        StubURLProtocol.respond(url, body: d)
        try serve([.init(categoryID: "science", version: 2, url: "p.json", sha256: sha(d), questionCount: 0)])
        _ = await store().refresh()
        let cached = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path).filter { $0.hasSuffix(".json") }) ?? []
        XCTAssertTrue(cached.isEmpty)
    }

    func testValidPackStillCaches() async throws {
        let d = try JSONEncoder().encode(pack("science"))
        let url = URL(string: "https://content.example.test/zap/p.json")!
        StubURLProtocol.respond(url, body: d)
        try serve([.init(categoryID: "science", version: 2, url: "p.json", sha256: sha(d), questionCount: 1)])
        let bank = await store().refresh()
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 2)
    }

    func testOversizedRealtimeFrameIsDropped() {
        let ok = RealtimeMessage.hello(name: "Riley", category: "science", chose: true).encoded()
        XCTAssertNotNil(RealtimeMessage.decode(ok))
        let big = RealtimeMessage.hello(name: String(repeating: "W", count: RealtimeMessage.maxFrameBytes), category: "x", chose: false).encoded()
        XCTAssertNil(RealtimeMessage.decode(big))
        let draw = RealtimeMessage.draw(round: 6, slots: Array(0..<9), busted: false, pot: 21).encoded()
        XCTAssertNotNil(RealtimeMessage.decode(draw))
    }
}
