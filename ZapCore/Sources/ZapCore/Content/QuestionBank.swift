import Foundation

/// In-memory question bank assembled from one or more `QuestionPack`s. Holds
/// the merged set of categories + their questions and derives deterministic
/// per-match question orderings from a category + seed.
///
/// This type is pure (no I/O). `ContentStore` is responsible for loading packs
/// from the bundle / OTA cache and constructing a bank.
public struct QuestionBank: Sendable, Equatable {
    public private(set) var packsByCategory: [String: QuestionPack]

    public init(packs: [QuestionPack]) {
        var map: [String: QuestionPack] = [:]
        for pack in packs {
            // Last write wins, but prefer the higher version when merging
            // a bundled pack with an OTA pack for the same category.
            if let existing = map[pack.category.id], existing.version >= pack.version { continue }
            map[pack.category.id] = pack
        }
        self.packsByCategory = map
    }

    /// All categories, sorted by title for a stable UI order.
    public var categories: [TriviaCategory] {
        packsByCategory.values.map(\.category).sorted { $0.title < $1.title }
    }

    public func category(_ id: String) -> TriviaCategory? {
        packsByCategory[id]?.category
    }

    public func questions(in categoryID: String) -> [Question] {
        packsByCategory[categoryID]?.validQuestions ?? []
    }

    /// Deterministic question order for a match: shuffle the category's valid
    /// questions with a `SeededRNG(seed:)`. Same category contents + same seed
    /// → identical order on every device, which is what keeps an online or
    /// iMessage match fair without shipping the question list across the wire.
    public func questionOrder(categoryID: String, seed: UInt64) -> [Question] {
        var rng = SeededRNG(seed: seed)
        // Sort by id first so the *input* order is itself deterministic
        // regardless of how the pack JSON happened to be ordered, then shuffle.
        let stable = questions(in: categoryID).sorted { $0.id.uuidString < $1.id.uuidString }
        return stable.seededShuffled(using: &rng)
    }

    /// The N questions a match will actually use, in order. Wraps if the pack
    /// has fewer than `count` questions (small categories still play).
    ///
    /// `recentlySeenIDs` — for solo/local play only; pass the IDs of questions
    /// the player has already seen in recent sessions. Fresh questions are
    /// drawn first; already-seen ones fill remaining slots. Pass `[]` (default)
    /// for multiplayer so both clients derive an identical order from the seed alone.
    public func matchQuestions(
        categoryID: String,
        seed: UInt64,
        count: Int,
        excluding recentlySeenIDs: Set<UUID> = []
    ) -> [Question] {
        // Defence in depth: `count` can originate from a peer. Never allocate
        // or trap on a negative / absurd value.
        let count = max(0, min(count, 1_000))
        let ordered = questionOrder(categoryID: categoryID, seed: seed)
        guard !ordered.isEmpty, count > 0 else { return [] }
        // Shuffle each question's ANSWERS deterministically too, so the correct
        // option isn't stuck in a predictable slot (some packs were authored
        // correct-answer-first). The per-question seed mixes the match seed with
        // the question id, so both players in a match agree on the order.
        func withShuffledAnswers(_ q: Question) -> Question {
            q.shufflingAnswers(seed: seed ^ q.id.stableSeed64)
        }
        // When a recent-history set is provided, partition into fresh and stale
        // so unseen questions are always preferred before cycling back to
        // already-seen ones. Within each partition the seeded shuffle order is
        // preserved, keeping the overall selection unpredictable.
        let pool: [Question]
        if recentlySeenIDs.isEmpty {
            pool = ordered
        } else {
            let fresh = ordered.filter { !recentlySeenIDs.contains($0.id) }
            let stale = ordered.filter { recentlySeenIDs.contains($0.id) }
            pool = fresh + stale
        }
        if pool.count >= count { return pool.prefix(count).map(withShuffledAnswers) }
        var result: [Question] = []
        var i = 0
        while result.count < count {
            result.append(withShuffledAnswers(pool[i % pool.count]))
            i += 1
        }
        return result
    }

    public var isEmpty: Bool { packsByCategory.isEmpty }
}
