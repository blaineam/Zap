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
        /// The user's language preference order (BCP-47 tags). Each category
        /// resolves to the first preferred language that has a translated
        /// pack, falling back to the base English pack otherwise. Defaults to
        /// the system-wide list.
        public var preferredLanguages: [String]

        public init(manifestURL: URL?, bundledPacksDirectory: URL?, cacheDirectory: URL? = nil,
                    preferredLanguages: [String] = Locale.preferredLanguages) {
            self.manifestURL = manifestURL
            self.bundledPacksDirectory = bundledPacksDirectory
            self.cacheDirectory = cacheDirectory ?? ContentStore.defaultCacheDirectory()
            self.preferredLanguages = preferredLanguages
        }
    }

    /// Hard caps on what the (unsigned-manifest) content host can make us
    /// buffer or write. The largest shipped pack is ~0.4 MB.
    public static let maxManifestBytes = 1_000_000
    public static let maxPackBytes = 5_000_000
    static let maxManifestPacks = 200
    /// Total pack bytes one `refresh()` may pull (the shipped catalogue is ~13 MB
    /// across every language; a hostile manifest must not be able to stream
    /// hundreds of 5 MB packs onto the device).
    static let maxRefreshBytes = 64_000_000
    /// Pack versions are small counters; anything beyond this is a poisoning
    /// attempt (a huge version would outrank every future legitimate pack).
    static let maxPackVersion = 1_000_000

    private let config: Config
    private let session: URLSession
    private var refreshBytesUsed = 0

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
        Self.offlineBank(bundledPacksDirectory: config.bundledPacksDirectory,
                         cacheDirectory: config.cacheDirectory,
                         preferredLanguages: config.preferredLanguages)
    }

    /// Synchronous, actor-free offline bank — usable from a stored-property
    /// initializer (e.g. the iMessage extension) where `await` isn't allowed.
    /// Only reads files, so it needs no actor isolation.
    ///
    /// Language fallback: packs are grouped per (category, language); for each
    /// category the first entry in the user's normalized preference order that
    /// has a pack wins, and the base English pack is the guaranteed floor —
    /// a category with no translation simply plays in English.
    public nonisolated static func offlineBank(bundledPacksDirectory: URL?, cacheDirectory: URL? = nil,
                                               preferredLanguages: [String] = Locale.preferredLanguages) -> QuestionBank {
        let cacheDir = cacheDirectory ?? defaultCacheDirectory()
        // (categoryID, languageKey) → best-version pack.
        struct Slot: Hashable { let category: String; let language: String }
        var bySlot: [Slot: QuestionPack] = [:]
        func merge(_ pack: QuestionPack) {
            let slot = Slot(category: pack.category.id, language: pack.languageKey)
            // Later layers win only when their version is newer.
            if let existing = bySlot[slot], existing.version >= pack.version { return }
            bySlot[slot] = pack
        }
        let bundledDir = bundledPacksDirectory ?? Bundle.module.url(forResource: "bundled", withExtension: nil)
        if let bundledDir { for pack in decodePacks(in: bundledDir) { merge(pack) } }
        for pack in decodePacks(in: cacheDir) { merge(pack) }

        let order = ContentLanguage.preferenceOrder(preferredLanguages)
        let categories = Set(bySlot.keys.map(\.category))
        var selected: [QuestionPack] = []
        for category in categories {
            for language in order {
                if let pack = bySlot[Slot(category: category, language: language)] {
                    selected.append(pack)
                    break
                }
            }
        }
        return QuestionBank(packs: selected)
    }

    /// Fetch the manifest and download any newer packs, verifying sha256.
    /// Returns a freshly assembled bank (bundled ⊕ cache ⊕ newly fetched).
    /// On any network failure, returns the current offline bank unchanged.
    @discardableResult
    public func refresh() async -> QuestionBank {
        guard let manifestURL = config.manifestURL, Self.isHTTPS(manifestURL) else { return loadOfflineBank() }
        do {
            let data = try await download(manifestURL, maxBytes: Self.maxManifestBytes)
            let manifest = try JSONDecoder().decode(ContentManifest.self, from: data)
            guard manifest.packs.count <= Self.maxManifestPacks else { return loadOfflineBank() }
            refreshBytesUsed = 0
            try ensureCacheDirectory()
            // Version floor we already have available offline per
            // (category, language) — bundled ⊕ cache — so first launch doesn't
            // re-download packs the app already ships.
            let have = availableVersions()
            let languageOrder = ContentLanguage.preferenceOrder(config.preferredLanguages)
            for ref in manifest.packs {
                // Base (English) pack.
                if (have["\(ref.categoryID)|en"] ?? -1) < ref.version {
                    await fetchPack(url: ref.url, sha256: ref.sha256, manifestURL: manifestURL,
                                    categoryID: ref.categoryID, languageKey: "en", version: ref.version)
                }
                // The best-matching translated variant, if the manifest offers
                // one for a language the user prefers over English.
                if let localizations = ref.localizations, !localizations.isEmpty {
                    let byKey = Dictionary(localizations.map { (ContentLanguage.normalize($0.key), $0.value) },
                                           uniquingKeysWith: { a, _ in a })
                    for language in languageOrder {
                        if language == "en" { break } // English outranks the remaining preferences
                        guard let loc = byKey[language] else { continue }
                        if (have["\(ref.categoryID)|\(language)"] ?? -1) < ref.version {
                            await fetchPack(url: loc.url, sha256: loc.sha256, manifestURL: manifestURL,
                                            categoryID: ref.categoryID, languageKey: language, version: ref.version)
                        }
                        break
                    }
                }
            }
        } catch {
            // Any failure → fall back to whatever we have offline.
            return loadOfflineBank()
        }
        return loadOfflineBank()
    }

    // MARK: - Cache

    /// Highest pack version we hold offline, keyed "categoryID|languageKey".
    private func availableVersions() -> [String: Int] {
        var have: [String: Int] = [:]
        var dirs: [URL] = [config.cacheDirectory]
        if let bundled = config.bundledPacksDirectory { dirs.append(bundled) }
        else if let bundled = Bundle.module.url(forResource: "bundled", withExtension: nil) { dirs.append(bundled) }
        for dir in dirs {
            for pack in Self.decodePacks(in: dir) {
                let key = "\(pack.category.id)|\(pack.languageKey)"
                have[key] = max(have[key] ?? -1, pack.version)
            }
        }
        return have
    }

    /// Download one pack, verify its sha256 + identity, and cache it under a
    /// language-suffixed filename ("general.de.json"; base packs keep
    /// "general.json"). Failures are silent — the offline bank stands.
    private func fetchPack(url raw: String, sha256: String, manifestURL: URL,
                           categoryID: String, languageKey: String, version: Int) async {
        // The manifest is unsigned, so every identifier it supplies becomes part
        // of a cache filename only after passing a strict allow-list (no path
        // separators, no "..").
        guard Self.isSafeIdentifier(categoryID), Self.isSafeIdentifier(languageKey) else { return }
        guard (0...Self.maxPackVersion).contains(version), refreshBytesUsed < Self.maxRefreshBytes else { return }
        guard let packURL = resolvePackURL(raw, manifestURL: manifestURL), Self.isHTTPS(packURL) else { return }
        guard let packData = try? await download(packURL, maxBytes: Self.maxPackBytes) else { return }
        refreshBytesUsed += packData.count
        guard verifySHA256(packData, expected: sha256) else { return }
        // The pack must be exactly what the manifest advertised and playable:
        // its own `version` is what the cache compares on every later launch,
        // so a self-declared huge version (or an empty pack) would otherwise
        // stick and block every legitimate update.
        guard let pack = try? JSONDecoder().decode(QuestionPack.self, from: packData),
              pack.category.id == categoryID, pack.languageKey == languageKey,
              pack.version == version, !pack.validQuestions.isEmpty else { return }
        let name = languageKey == "en" ? "\(categoryID).json" : "\(categoryID).\(languageKey).json"
        try? packData.write(to: config.cacheDirectory.appendingPathComponent(name), options: .atomic)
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
        if raw.lowercased().hasPrefix("https://") { return URL(string: raw) }
        // Anything else carrying a scheme (http:, file:, data:, ...) is refused;
        // only scheme-less relative references resolve against the manifest.
        if raw.contains(":") { return nil }
        return URL(string: raw, relativeTo: manifestURL.deletingLastPathComponent())?.absoluteURL
    }

    static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && (url.host?.isEmpty == false)
    }

    /// Category ids / language keys become cache filenames: lowercase
    /// alphanumerics, "-" and "_" only, bounded length.
    static func isSafeIdentifier(_ s: String) -> Bool {
        guard (1...64).contains(s.utf8.count) else { return false }
        return s.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2D || $0 == 0x5F }
    }

    /// Streamed download that aborts as soon as `maxBytes` is exceeded, so a
    /// hostile host cannot make us buffer an unbounded body.
    private func download(_ url: URL, maxBytes: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        if response.expectedContentLength > Int64(maxBytes) { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes { throw URLError(.dataLengthExceedsMaximum) }
        }
        return data
    }

    private func verifySHA256(_ data: Data, expected: String) -> Bool {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return hex.caseInsensitiveCompare(expected) == .orderedSame
    }
}
