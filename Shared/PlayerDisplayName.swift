import Foundation
import ZapCore

extension Player {
    /// The name to SHOW for this player. The built-in placeholder names
    /// ("You", "Challenger", "Opponent") are stored in English because they
    /// travel inside match payloads (iMessage, Game Center) and ZapCore has no
    /// catalog, so they are translated here, at display time. Real Game Center
    /// names pass through untouched.
    var shownName: String { Player.shownName(displayName) }

    static func shownName(_ name: String) -> String {
        switch name {
        case "You": return String(localized: "You")
        case "Challenger": return String(localized: "Challenger")
        case "Opponent": return String(localized: "Opponent")
        default: return name
        }
    }
}
