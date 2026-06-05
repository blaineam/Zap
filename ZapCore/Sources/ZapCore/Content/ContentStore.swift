import Foundation
import CryptoKit

/// Loads question packs from three layers, newest wins:
///   1. **Bundled snapshot** — `Content/bundled/*.json` shipped in the app,
///      always available offline. The floor the bank can never drop below.
///   2. **OTA cache** — packs previously downloaded, cached in Application
///      Support, surviving launches.
///   3. **Network** — fetch the manifest, download any pack whose version is
///      newer than what's cached (verifying sha256), update the cache.
///
/// Pure actor — no UI dependency. The app wraps it in an `ObservableObject`.
public actor ContentStore {

    public struct Config: Sendable {
        /// HTTPS URL of the content manifest. Relative pack URLs in the
        /// manifest resolve against this URL's directory.
        public var manifestURL: URL?
        /// Where bundled fallback packs live (the ZapCore resource bundle by
        /// default; the app passes its own bundle root too).
        public var bundledPacksDirectory: URL?
        /// Where to cache OTA packs. Defaults to Application Support/ZapContent.
        public var cacheDirectory: URL

        public init(manifestURL: URL?, bundledPacksDirectory: URL?, cacheDirectory: URL? = nil) {
            self.manifestURL = manifestURL
            self.bundledPacksDirectory = bundledPacksDirectory
            self.cacheDirectory = cacheDirectory ?? ContentStore.defaultCacheDirectory()
        }
    }

    private let config: Config
    private let session: URLSession

    public init(config: Config, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ZapContent", isDirectory: true)
    }

    // MARK: - Public API

    /// Build a bank from bundled + cached packs only. Synchronous-feeling,
    /// never touches the network — call this at launch so the user can play
    /// immediately, then call `refresh()` in the background.
    public func loadOfflineBank() -> QuestionBank {
        Self.offlineBank(bundledPacksDirectory: config.bundledPacksDirectory, cacheDirectory: config.cacheDirectory)
    }

    /// Synchronous, actor-free offline bank — usable from a stored-property
    /// initializer (e.g. the iMessage extension) where `await` isn't allowed.
    /// Only reads files, so it needs no actor isolation.
    public nonisolated static func offlineBank(bundledPacksDirectory: URL?, cacheDirectory: URL? = nil) -> QuestionBank {
        let cacheDir = cacheDirectory ?? defaultCacheDirectory()
        var byCategory: [String: QuestionPack] = [:]
        let bundledDir = bundledPacksDirectory ?? Bundle.module.url(forResource: "bundled", withExtension: nil)
        if let bundledDir { for pack in decodePacks(in: bundledDir) { byCategory[pack.category.id] = pack } }
        for pack in decodePacks(in: cacheDir) {
            // OTA cache wins only when its version is newer.
            if let existing = byCategory[pack.category.id], existing.version >= pack.version { continue }
            byCategory[pack.category.id] = pack
        }
        return QuestionBank(packs: Array(byCategory.values))
    }

    /// Fetch the manifest and download any newer packs, verifying sha256.
    /// Returns a freshly assembled bank (bundled ⊕ cache ⊕ newly fetched).
    /// On any network failure, returns the current offline bank unchanged.
    @discardableResult
    public func refresh() async -> QuestionBank {
        guard let manifestURL = config.manifestURL else { return loadOfflineBank() }
        do {
            let (data, response) = try await session.data(from: manifestURL)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
                return loadOfflineBank()
            }
            let manifest = try JSONDecoder().decode(ContentManifest.self, from: data)
            try ensureCacheDirectory()
            // Version floor we already have available offline (bundled ⊕ cache),
            // so first launch doesn't re-download packs the app already ships.
            let offline = loadOfflineBank()
            for ref in manifest.packs {
                let haveVersion = offline.packsByCategory[ref.categoryID]?.version
                    ?? cachedPack(categoryID: ref.categoryID)?.version ?? -1
                if haveVersion >= ref.version {
                    continue // bundled/cached copy is this version or newer
                }
                guard let packURL = resolvePackURL(ref.url, manifestURL: manifestURL) else { continue }
                guard let packData = try? await download(packURL) else { continue }
                guard verifySHA256(packData, expected: ref.sha256) else { continue }
                guard let pack = try? JSONDecoder().decode(QuestionPack.self, from: packData),
                      pack.category.id == ref.categoryID else { continue }
                writeCache(packData, categoryID: ref.categoryID)
            }
        } catch {
            // Any failure → fall back to whatever we have offline.
            return loadOfflineBank()
        }
        return loadOfflineBank()
    }

    // MARK: - Cache

    private func cachedPack(categoryID: String) -> QuestionPack? {
        let url = config.cacheDirectory.appendingPathComponent("\(categoryID).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(QuestionPack.self, from: data)
    }

    private func writeCache(_ data: Data, categoryID: String) {
        let url = config.cacheDirectory.appendingPathComponent("\(categoryID).json")
        try? data.write(to: url, options: .atomic)
    }

    private func ensureCacheDirectory() throws {
        try FileManager.default.createDirectory(at: config.cacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Helpers

    nonisolated static func decodePacks(in directory: URL) -> [QuestionPack] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? JSONDecoder().decode(QuestionPack.self, from: $0) }
    }

    private func resolvePackURL(_ raw: String, manifestURL: URL) -> URL? {
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") { return URL(string: raw) }
        return URL(string: raw, relativeTo: manifestURL.deletingLastPathComponent())?.absoluteURL
    }

    private func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func verifySHA256(_ data: Data, expected: String) -> Bool {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return hex.caseInsensitiveCompare(expected) == .orderedSame
    }
}
