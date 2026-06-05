import Foundation

/// A trivia category. The `id` is the stable key used in question packs,
/// the content manifest, and `Match.categoryID`. Display metadata (title,
/// SF Symbol, accent colour) travels with it so the UI never hardcodes a
/// category list — categories are data, delivered over-the-air.
public struct TriviaCategory: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: String          // e.g. "general", "science", "history"
    public var title: String       // e.g. "General Knowledge"
    public var symbol: String      // SF Symbol name
    public var accentHex: String   // accent colour (no leading '#')

    public init(id: String, title: String, symbol: String, accentHex: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.accentHex = accentHex
    }
}

public enum Difficulty: String, Codable, Sendable, CaseIterable {
    case easy, medium, hard

    /// Base point value for a correct answer at this difficulty.
    public var basePoints: Int {
        switch self {
        case .easy: return 100
        case .medium: return 150
        case .hard: return 200
        }
    }
}
