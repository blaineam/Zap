import Foundation
import ZapCore

/// Tracks which question IDs the local player has seen recently, per category.
/// Persisted to UserDefaults across launches so that future games prefer unseen
/// questions. Once the entire pool for a category has been seen, the history for
/// that category clears automatically — cycling through all questions before any
/// are repeated rather than randomly re-showing the same small subset.
///
/// Thread-safe: all access is expected on the MainActor / main thread.
final class QuestionHistory {
    static let shared = QuestionHistory()

    private let defaults: UserDefaults
    private let storageKey = "com.wemiller.zap.questionHistory.v1"

    /// `defaults` is injectable for tests; production uses `shared` (standard defaults).
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Public interface

    /// IDs of questions already seen for this category. Pass to
    /// `QuestionBank.matchQuestions(excluding:)` when starting a solo or
    /// pass-and-play match to push fresh questions to the front.
    func seenIDs(for categoryID: String) -> Set<UUID> {
        load()[categoryID] ?? []
    }

    /// Record that these question IDs were shown in a completed match.
    /// `totalAvailable` is the size of the current question pool for that
    /// category — once all questions have been seen, the history clears so the
    /// next cycle starts fresh.
    func recordSeen(_ questionIDs: [UUID], categoryID: String, totalAvailable: Int) {
        guard !questionIDs.isEmpty else { return }
        var history = load()
        var seen = history[categoryID] ?? []
        seen.formUnion(questionIDs)
        // Reset when the entire pool has been covered so the player cycles
        // through every question before seeing any repeat.
        if seen.count >= totalAvailable {
            seen.removeAll()
        }
        history[categoryID] = seen.isEmpty ? nil : seen
        save(history)
    }

    // MARK: - Persistence

    private func load() -> [String: Set<UUID>] {
        guard let data = defaults.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return [:] }
        return raw.compactMapValues { strings in
            let ids = strings.compactMap { UUID(uuidString: $0) }
            return ids.isEmpty ? nil : Set(ids)
        }
    }

    private func save(_ history: [String: Set<UUID>]) {
        let raw = history.compactMapValues { ids -> [String]? in
            ids.isEmpty ? nil : ids.map(\.uuidString)
        }
        let data = try? JSONEncoder().encode(raw)
        defaults.set(data, forKey: storageKey)
    }
}
