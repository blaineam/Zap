import Foundation

/// Language matching for localized question packs.
///
/// Packs are tagged with a BCP-47 code (`QuestionPack.language`, nil = the
/// base English pack). Selection normalizes both the pack tag and the user's
/// preferred languages down to a compact key so "de-DE", "de-AT" and "de" all
/// pick the "de" pack, Chinese resolves by script (Hans/Hant), and Portuguese
/// keeps its regional split (pt-BR vs pt-PT).
public enum ContentLanguage {

    /// Normalize any BCP-47 tag to the compact key used for pack selection.
    /// "de-DE" → "de", "zh-Hans-CN" / "zh-CN" → "zh-hans", "zh-TW" →
    /// "zh-hant", "pt" / "pt-BR" → "pt-br", "pt-PT" → "pt-pt", "en-GB" → "en".
    public static func normalize(_ tag: String) -> String {
        let lower = tag.lowercased().replacingOccurrences(of: "_", with: "-")
        let parts = lower.split(separator: "-").map(String.init)
        guard let primary = parts.first, !primary.isEmpty else { return lower }
        let subtags = parts.dropFirst()
        switch primary {
        case "zh":
            if subtags.contains("hant") || subtags.contains("tw") || subtags.contains("hk") || subtags.contains("mo") {
                return "zh-hant"
            }
            return "zh-hans"
        case "pt":
            return subtags.contains("pt") ? "pt-pt" : "pt-br"
        default:
            return primary
        }
    }

    /// The user's content-language preference order, normalized and deduped,
    /// always ending in "en" (the base packs every install ships with).
    public static func preferenceOrder(_ preferredLanguages: [String] = Locale.preferredLanguages) -> [String] {
        var seen = Set<String>()
        var order: [String] = []
        for tag in preferredLanguages {
            let key = normalize(tag)
            if seen.insert(key).inserted { order.append(key) }
        }
        if seen.insert("en").inserted { order.append("en") }
        return order
    }
}
