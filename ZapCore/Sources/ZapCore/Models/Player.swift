import Foundation

public struct Player: Codable, Sendable, Equatable, Identifiable {
    public let id: String            // GameCenter gamePlayerID or local/iMessage UUID string
    public var displayName: String
    public var avatarSymbol: String  // SF Symbol name used for the avatar tile
    /// Hex string (without `#`) for the player's accent colour — their score
    /// chip + correct-answer zap render in this colour. P1 defaults to the
    /// Zap electric yellow, P2 to electric blue.
    public var colorHex: String

    public init(
        id: String,
        displayName: String,
        avatarSymbol: String = "person.crop.circle.fill",
        colorHex: String = "FFD400"
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarSymbol = avatarSymbol
        self.colorHex = colorHex
    }

    // Custom decoder so older Match payloads still decode cleanly — a missing
    // avatar/colour falls back to the defaults rather than failing the whole
    // match decode (Game Center may hold in-flight matches from older builds).
    private enum CodingKeys: String, CodingKey {
        case id, displayName, avatarSymbol, colorHex
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.avatarSymbol = (try? c.decode(String.self, forKey: .avatarSymbol)) ?? "person.crop.circle.fill"
        self.colorHex = (try? c.decode(String.self, forKey: .colorHex)) ?? "FFD400"
    }

    /// Local device holder for Solo / Pass N' Play. Slot one.
    public static let localGuest = Player(
        id: "local.guest",
        displayName: "You",
        avatarSymbol: "person.crop.circle.fill",
        colorHex: "FFD400" // electric yellow
    )

    /// Local challenger for Pass N' Play. Slot two.
    public static let localChallenger = Player(
        id: "local.challenger",
        displayName: "Challenger",
        avatarSymbol: "person.crop.circle.fill.badge.checkmark",
        colorHex: "1FB6FF" // electric blue
    )

    /// Stamp the two players with distinct accent colours so their score
    /// chips + zap effects always read as different. P1 yellow, P2 blue.
    public static func stampDistinctColors(p1: inout Player, p2: inout Player) {
        p1.colorHex = "FFD400"
        p2.colorHex = "1FB6FF"
    }
}
