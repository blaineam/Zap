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
        guard let manifestURL = config.manifestURL else { return loadOfflineBank() }
        do {
            let (data, response) = try await session.data(from: manifestURL)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
                return loadOfflineBank()
            }
            let manifest = try JSONDecoder().decode(ContentManifest.self, from: data)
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
                                    categoryID: ref.categoryID, languageKey: "en")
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
                                            categoryID: ref.categoryID, languageKey: language)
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
                           categoryID: String, languageKey: String) async {
        guard let packURL = resolvePackURL(raw, manifestURL: manifestURL) else { return }
        guard let packData = try? await download(packURL) else { return }
        guard verifySHA256(packData, expected: sha256) else { return }
        guard let pack = try? JSONDecoder().decode(QuestionPack.self, from: packData),
              pack.category.id == categoryID, pack.languageKey == languageKey else { return }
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
