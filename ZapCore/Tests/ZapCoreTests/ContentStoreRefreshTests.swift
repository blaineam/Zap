import XCTest
import CryptoKit
@testable import ZapCore

/// Hermetic tests for the OTA path (`ContentStore.refresh()`): every request
/// is answered by `StubURLProtocol`, the bundled and cache layers live in
/// per-test temp directories, and fixture packs are built in code.
final class ContentStoreRefreshTests: XCTestCase {

    private var root: URL!
    private var bundledDir: URL!
    private var cacheDir: URL!
    private let manifestURL = URL(string: "https://content.example.test/zap/content/manifest.json")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZapContentStoreTests-\(UUID().uuidString)", isDirectory: true)
        bundledDir = root.appendingPathComponent("bundled", isDirectory: true)
        cacheDir = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: bundledDir, withIntermediateDirectories: true)
        StubURLProtocol.reset()
    }

    override func tearDownWithError() throws {
        StubURLProtocol.reset()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    private func pack(_ category: String, version: Int, language: String? = nil,
                      prompts: [String]? = nil, title: String? = nil) -> QuestionPack {
        let cat = TriviaCategory(id: category, title: title ?? category.capitalized, symbol: "star", accentHex: "FFD400")
        let qs = (prompts ?? ["\(category) v\(version) q1", "\(category) v\(version) q2"]).enumerated().map { i, p in
            Question(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i + 1))!,
                     categoryID: category, prompt: p, answers: ["a", "b", "c", "d"], correctIndex: 0)
        }
        return QuestionPack(category: cat, version: version, questions: qs, language: language)
    }

    private func data(_ pack: QuestionPack) throws -> Data { try JSONEncoder().encode(pack) }

    private func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    private func writeBundled(_ pack: QuestionPack, name: String) throws {
        try data(pack).write(to: bundledDir.appendingPathComponent(name))
    }

    private func manifestData(_ refs: [ContentManifest.PackRef]) throws -> Data {
        try JSONEncoder().encode(ContentManifest(version: 1, generatedAt: "2026-10-04T00:00:00Z", packs: refs))
    }

    private func store(languages: [String] = ["en"], manifest: URL? = nil, useManifest: Bool = true) -> ContentStore {
        ContentStore(config: .init(manifestURL: useManifest ? (manifest ?? manifestURL) : nil,
                                   bundledPacksDirectory: bundledDir,
                                   cacheDirectory: cacheDir,
                                   preferredLanguages: languages),
                     session: StubURLProtocol.session())
    }

    private func cachedFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []).sorted()
    }

    // MARK: - (a) newer pack with correct sha256 is downloaded, cached, and wins

    func testNewerVerifiedPackIsCachedAndWins() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        let v2 = pack("science", version: 2, prompts: ["fresh one", "fresh two", "fresh three"])
        let v2Data = try data(v2)
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(v2Data), questionCount: 3)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: v2Data)

        let bank = await store().refresh()

        XCTAssertEqual(bank.packsByCategory["science"]?.version, 2)
        XCTAssertEqual(bank.questions(in: "science").map(\.prompt), ["fresh one", "fresh two", "fresh three"])
        XCTAssertEqual(cachedFiles(), ["science.json"])
        XCTAssertEqual(try Data(contentsOf: cacheDir.appendingPathComponent("science.json")), v2Data,
                       "The cached file must be the verified bytes verbatim")
        // And a later offline load (next launch, no network) still sees v2.
        let offline = ContentStore.offlineBank(bundledPacksDirectory: bundledDir, cacheDirectory: cacheDir,
                                               preferredLanguages: ["en"])
        XCTAssertEqual(offline.packsByCategory["science"]?.version, 2)
    }

    // MARK: - (b) sha256 mismatch is rejected

    func testSHA256MismatchIsRejectedAndNothingIsCached() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        let v2Data = try data(pack("science", version: 2))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json",
                  sha256: String(repeating: "0", count: 64), questionCount: 2)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: v2Data)

        let bank = await store().refresh()

        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1, "Unverified bytes must never replace the bundled pack")
        XCTAssertEqual(cachedFiles(), [])
        XCTAssertEqual(StubURLProtocol.requestedURLs.count, 2, "The pack was fetched, then rejected")
    }

    func testSHA256ComparisonIsCaseInsensitive() async throws {
        let v2Data = try data(pack("science", version: 2))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(v2Data).uppercased(), questionCount: 2)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: v2Data)
        let bank = await store().refresh()
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 2)
    }

    // MARK: - (c) identity check

    func testPackWithWrongCategoryIsRejected() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        // Manifest says "science" but the bytes (correctly hashed) are a history pack.
        let impostor = try data(pack("history", version: 5))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 5, url: "science.pack.json", sha256: sha(impostor), questionCount: 2)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: impostor)

        let bank = await store().refresh()
        XCTAssertNil(bank.packsByCategory["history"], "A mislabeled pack must not inject a category")
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
        XCTAssertEqual(cachedFiles(), [])
    }

    func testPackWithWrongLanguageIsRejected() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        // The base slot is served a French pack.
        let french = try data(pack("science", version: 2, language: "fr"))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(french), questionCount: 2)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: french)

        let bank = await store(languages: ["fr", "en"]).refresh()
        XCTAssertEqual(cachedFiles(), [])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
        XCTAssertNil(bank.packsByCategory["science"]?.language)
    }

    func testNonPackJSONIsRejected() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        let junk = Data(#"{"hello":"world"}"#.utf8)
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(junk), questionCount: 2)
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: junk)
        let bank = await store().refresh()
        XCTAssertEqual(cachedFiles(), [])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
    }

    // MARK: - (d) HTTP failure / network failure → offline bank unchanged

    func testManifest404ReturnsOfflineBank() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        StubURLProtocol.respond(manifestURL, status: 404, body: Data("not found".utf8))
        let s = store()
        let offline = await s.loadOfflineBank()
        let refreshed = await s.refresh()
        XCTAssertEqual(refreshed, offline)
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    func testManifest500ReturnsOfflineBank() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        StubURLProtocol.respond(manifestURL, status: 500, body: try manifestData([
            .init(categoryID: "science", version: 9, url: "science.pack.json", sha256: "x", questionCount: 2)
        ]))
        let refreshed = await store().refresh()
        XCTAssertEqual(refreshed.packsByCategory["science"]?.version, 1)
        XCTAssertEqual(StubURLProtocol.requestedURLs.count, 1, "A 5xx manifest must not be parsed or followed")
    }

    func testNetworkErrorReturnsOfflineBank() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        StubURLProtocol.fail(manifestURL, with: URLError(.notConnectedToInternet))
        let refreshed = await store().refresh()
        XCTAssertEqual(refreshed.packsByCategory["science"]?.version, 1)
        XCTAssertEqual(refreshed.categories.map(\.id), ["science"])
    }

    func testMalformedManifestReturnsOfflineBank() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        StubURLProtocol.respond(manifestURL, body: Data("<html>captive portal</html>".utf8))
        let refreshed = await store().refresh()
        XCTAssertEqual(refreshed.packsByCategory["science"]?.version, 1)
    }

    func testPack404KeepsOtherPacksFlowing() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        let hist = try data(pack("history", version: 3))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: "dead", questionCount: 2),
            .init(categoryID: "history", version: 3, url: "history.pack.json", sha256: sha(hist), questionCount: 2),
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, status: 404, body: Data())
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/history.pack.json")!, body: hist)
        let bank = await store().refresh()
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
        XCTAssertEqual(bank.packsByCategory["history"]?.version, 3)
        XCTAssertEqual(cachedFiles(), ["history.json"])
    }

    // MARK: - (e) already-held versions are not requested

    func testPacksAlreadyHeldAtSameOrHigherVersionAreNotRequested() async throws {
        try writeBundled(pack("science", version: 4), name: "science.json")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try data(pack("history", version: 6)).write(to: cacheDir.appendingPathComponent("history.json"))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 4, url: "science.pack.json", sha256: "x", questionCount: 2), // same as bundled
            .init(categoryID: "history", version: 5, url: "history.pack.json", sha256: "x", questionCount: 2), // older than cache
        ]))
        let bank = await store().refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL], "Only the manifest should be fetched")
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 4)
        XCTAssertEqual(bank.packsByCategory["history"]?.version, 6)
    }

    // MARK: - (f) URL resolution

    func testRelativeAndAbsolutePackURLsResolve() async throws {
        let a = try data(pack("science", version: 2))
        let b = try data(pack("history", version: 2))
        let c = try data(pack("music", version: 2))
        let absolute = URL(string: "https://cdn.example.test/other/history.pack.json")!
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(a), questionCount: 2),
            .init(categoryID: "history", version: 2, url: absolute.absoluteString, sha256: sha(b), questionCount: 2),
            .init(categoryID: "music", version: 2, url: "packs/music.pack.json", sha256: sha(c), questionCount: 2),
        ]))
        let sciURL = URL(string: "https://content.example.test/zap/content/science.pack.json")!
        let musURL = URL(string: "https://content.example.test/zap/content/packs/music.pack.json")!
        StubURLProtocol.respond(sciURL, body: a)
        StubURLProtocol.respond(absolute, body: b)
        StubURLProtocol.respond(musURL, body: c)

        let bank = await store().refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL, sciURL, absolute, musURL])
        XCTAssertEqual(Set(bank.categories.map(\.id)), ["science", "history", "music"])
    }

    // MARK: - (g) localization

    private func localizedFixture() throws -> (base: Data, de: Data, fr: Data) {
        let base = try data(pack("science", version: 2))
        let de = try data(pack("science", version: 2, language: "de", prompts: ["Frage eins", "Frage zwei"], title: "Wissenschaft"))
        let fr = try data(pack("science", version: 2, language: "fr", prompts: ["Question un", "Question deux"], title: "Science FR"))
        StubURLProtocol.respond(manifestURL, body: try manifestData([
            .init(categoryID: "science", version: 2, url: "science.pack.json", sha256: sha(base), questionCount: 2,
                  localizations: [
                    "de": .init(url: "science.de.pack.json", sha256: sha(de), questionCount: 2, translatedCount: 2),
                    "fr": .init(url: "science.fr.pack.json", sha256: sha(fr), questionCount: 2, translatedCount: 2),
                  ])
        ]))
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.pack.json")!, body: base)
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.de.pack.json")!, body: de)
        StubURLProtocol.respond(URL(string: "https://content.example.test/zap/content/science.fr.pack.json")!, body: fr)
        return (base, de, fr)
    }

    func testPreferredTranslationIsFetchedAndCachedWithLanguageSuffix() async throws {
        let fx = try localizedFixture()
        let bank = await store(languages: ["de-DE", "fr", "en"]).refresh()

        XCTAssertEqual(cachedFiles(), ["science.de.json", "science.json"], "Only the first preferred translation is fetched")
        XCTAssertEqual(try Data(contentsOf: cacheDir.appendingPathComponent("science.de.json")), fx.de)
        XCTAssertEqual(bank.packsByCategory["science"]?.language, "de")
        XCTAssertEqual(bank.category("science")?.title, "Wissenschaft")
        XCTAssertFalse(StubURLProtocol.requestedURLs.contains { $0.lastPathComponent == "science.fr.pack.json" })
    }

    func testEnglishOutranksLaterPreferencesSoNoTranslationIsFetched() async throws {
        _ = try localizedFixture()
        let bank = await store(languages: ["en-US", "de"]).refresh()
        XCTAssertEqual(cachedFiles(), ["science.json"])
        XCTAssertEqual(StubURLProtocol.requestedURLs.map(\.lastPathComponent), ["manifest.json", "science.pack.json"])
        XCTAssertNil(bank.packsByCategory["science"]?.language)
    }

    func testUnofferedLanguageFallsThroughToNextPreference() async throws {
        _ = try localizedFixture()
        let bank = await store(languages: ["ja", "fr-CA", "en"]).refresh()
        XCTAssertEqual(cachedFiles(), ["science.fr.json", "science.json"])
        XCTAssertEqual(bank.packsByCategory["science"]?.language, "fr")
    }

    func testAlreadyHeldTranslationIsNotRefetched() async throws {
        _ = try localizedFixture()
        try writeBundled(pack("science", version: 2), name: "science.json")
        try writeBundled(pack("science", version: 2, language: "de"), name: "science.de.json")
        _ = await store(languages: ["de", "en"]).refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [manifestURL])
    }

    // MARK: - (h) no manifest URL

    func testNilManifestURLMakesNoNetworkCalls() async throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        let bank = await store(useManifest: false).refresh()
        XCTAssertEqual(StubURLProtocol.requestedURLs, [])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
    }

    // MARK: - Offline layering

    func testCachedNewerPackOverridesBundled() throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try data(pack("science", version: 3, prompts: ["cached"])).write(to: cacheDir.appendingPathComponent("science.json"))
        let bank = ContentStore.offlineBank(bundledPacksDirectory: bundledDir, cacheDirectory: cacheDir, preferredLanguages: ["en"])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 3)
        XCTAssertEqual(bank.questions(in: "science").map(\.prompt), ["cached"])
    }

    func testOlderCachedPackNeverDropsBelowBundledFloor() throws {
        try writeBundled(pack("science", version: 5, prompts: ["bundled"]), name: "science.json")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try data(pack("science", version: 2, prompts: ["stale cache"])).write(to: cacheDir.appendingPathComponent("science.json"))
        let bank = ContentStore.offlineBank(bundledPacksDirectory: bundledDir, cacheDirectory: cacheDir, preferredLanguages: ["en"])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 5)
        XCTAssertEqual(bank.questions(in: "science").map(\.prompt), ["bundled"])
    }

    func testCorruptAndNonPackFilesInCacheAreSkipped() throws {
        try writeBundled(pack("science", version: 1), name: "science.json")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: cacheDir.appendingPathComponent("broken.json"))
        try Data(#"{"version":99}"#.utf8).write(to: cacheDir.appendingPathComponent("science.json"))
        try data(pack("history", version: 1)).write(to: cacheDir.appendingPathComponent("history.txt")) // wrong extension
        try data(pack("music", version: 1)).write(to: cacheDir.appendingPathComponent("music.JSON"))   // extension is case-insensitive
        let bank = ContentStore.offlineBank(bundledPacksDirectory: bundledDir, cacheDirectory: cacheDir, preferredLanguages: ["en"])
        XCTAssertEqual(Set(bank.categories.map(\.id)), ["science", "music"])
        XCTAssertEqual(bank.packsByCategory["science"]?.version, 1)
    }

    func testMissingDirectoriesYieldEmptyBank() {
        let bank = ContentStore.offlineBank(bundledPacksDirectory: root.appendingPathComponent("nope"),
                                            cacheDirectory: root.appendingPathComponent("nada"),
                                            preferredLanguages: ["en"])
        XCTAssertTrue(bank.isEmpty)
    }
}

// MARK: - URLProtocol stub

/// Serves canned responses keyed by absolute URL and records every request in
/// order. Unknown URLs fail with `URLError(.fileDoesNotExist)` so an unexpected
/// fetch can never silently succeed.
final class StubURLProtocol: URLProtocol {
    private enum Canned { case response(Int, Data), failure(URLError) }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var canned: [URL: Canned] = [:]
    nonisolated(unsafe) private static var log: [URL] = []

    static func reset() { lock.withLock { canned = [:]; log = [] } }
    static func respond(_ url: URL, status: Int = 200, body: Data) { lock.withLock { canned[url] = .response(status, body) } }
    static func fail(_ url: URL, with error: URLError) { lock.withLock { canned[url] = .failure(error) } }
    static var requestedURLs: [URL] { lock.withLock { log } }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let entry: Canned? = Self.lock.withLock {
            Self.log.append(url)
            return Self.canned[url]
        }
        switch entry {
        case .response(let status, let body)?:
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error)?:
            client?.urlProtocol(self, didFailWithError: error)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
        }
    }

    override func stopLoading() {}
}
