import Foundation
import XCTest
import ZapCore

/// Isolated UserDefaults suite per test, removed on teardown.
final class TestDefaults {
    let suiteName = "ZapTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: suiteName)! }
    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }
}

enum Fixtures {
    static func pack(_ category: String, count: Int = 20, version: Int = 1, title: String? = nil) -> QuestionPack {
        let cat = TriviaCategory(id: category, title: title ?? category.capitalized, symbol: "star", accentHex: "FFD400")
        let qs = (0..<count).map { i in
            Question(id: UUID(uuidString: String(format: "%08X-0000-0000-0000-%012d", abs(category.hashValueStable) & 0x7FFF_FFFF, i))!,
                     categoryID: category, prompt: "\(category) #\(i)", answers: ["A\(i)", "B\(i)", "C\(i)", "D\(i)"],
                     correctIndex: i % 4)
        }
        return QuestionPack(category: cat, version: version, questions: qs)
    }

    static func bank(_ categories: [String] = ["science"], count: Int = 20) -> QuestionBank {
        QuestionBank(packs: categories.map { pack($0, count: count) })
    }

    static func answer(_ correct: Bool, pts: Int = 0, secs: Double = 1, round: Int = 0,
                       draw: (UInt64, [Int])? = nil) -> AnsweredQuestion {
        AnsweredQuestion(questionID: UUID(), roundIndex: round, chosenIndex: correct ? 0 : 1, correct: correct,
                         secondsTaken: secs, pointsAwarded: pts, drawSeed: draw?.0, drawnSlots: draw?.1 ?? [])
    }

    static func match(rounds: Int = 3, originator: String? = nil) -> Match {
        Match(id: UUID(), categoryID: "science", totalRounds: rounds,
              player1: Player(id: "p1", displayName: "You"), player2: Player(id: "p2", displayName: "Challenger"),
              rangeSeed: 0xCAFE, iMessageOriginatorId: originator)
    }
}

private extension String {
    /// Deterministic (FNV-1a 32-bit) — `hashValue` is randomized per process.
    var hashValueStable: Int {
        var h: UInt32 = 2166136261
        for b in utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h)
    }
}

/// Canned-response URLProtocol keyed by absolute URL; unknown URLs fail. An
/// optional per-URL hook runs before the response is delivered.
final class StubURLProtocol: URLProtocol {
    private struct Canned { let status: Int; let body: Data; let onRequest: (() -> Void)? }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var canned: [URL: Canned] = [:]
    nonisolated(unsafe) private static var log: [URL] = []

    static func reset() { lock.withLock { canned = [:]; log = [] } }
    static func respond(_ url: URL, status: Int = 200, body: Data, onRequest: (() -> Void)? = nil) {
        lock.withLock { canned[url] = Canned(status: status, body: body, onRequest: onRequest) }
    }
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
        let entry: Canned? = Self.lock.withLock { Self.log.append(url); return Self.canned[url] }
        guard let entry else { client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist)); return }
        entry.onRequest?()
        let resp = HTTPURLResponse(url: url, statusCode: entry.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
