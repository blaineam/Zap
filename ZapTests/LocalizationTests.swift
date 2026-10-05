import XCTest
import ZapCore
@testable import Zap

/// String Catalog completeness and the display-time translation of the
/// placeholder player names that travel in match payloads (1.3.2 shipped
/// strings that bypassed the catalog; this keeps that from regressing).
final class LocalizationTests: XCTestCase {

    static let shippedLanguages = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]

    private func catalog() throws -> [String: Any] {
        // ZapTests/<file> → repo root is two levels up.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Localizable.xcstrings")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("Shared/Localizable.xcstrings not reachable from the test runner")
        }
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap(obj?["strings"] as? [String: Any])
    }

    /// Format specifiers by type, ignoring position ("%1$@" and "%@" are both "@").
    private func specifiers(_ s: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:ll|l|h)?([@dDuUxXoOfeEgGcCsSpaA])"#)
        let ns = s.replacingOccurrences(of: "%%", with: "") as NSString
        return regex.matches(in: ns as String, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }.sorted()
    }

    func testEveryTranslatableKeyIsTranslatedInEveryShippedLanguage() throws {
        var problems: [String] = []
        for (key, raw) in try catalog() {
            guard let entry = raw as? [String: Any] else { continue }
            if entry["shouldTranslate"] as? Bool == false { continue }
            let locs = entry["localizations"] as? [String: Any] ?? [:]
            for lang in Self.shippedLanguages {
                guard let loc = locs[lang] as? [String: Any] else { problems.append("\(lang): missing \"\(key)\""); continue }
                if let unit = loc["stringUnit"] as? [String: Any] {
                    let state = unit["state"] as? String
                    if state != "translated" { problems.append("\(lang): \"\(key)\" is \(state ?? "nil")") }
                    if (unit["value"] as? String ?? "").isEmpty { problems.append("\(lang): \"\(key)\" is empty") }
                } else if loc["variations"] == nil {
                    problems.append("\(lang): \"\(key)\" has no value")
                }
            }
        }
        XCTAssertTrue(problems.isEmpty, problems.sorted().prefix(25).joined(separator: "\n"))
    }

    func testTranslationsKeepTheSourceFormatSpecifiers() throws {
        // A mismatched specifier crashes String(format:) at runtime.
        var problems: [String] = []
        for (key, raw) in try catalog() {
            guard let entry = raw as? [String: Any],
                  let locs = entry["localizations"] as? [String: Any] else { continue }
            let source = ((locs["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? key
            let expected = specifiers(source)
            for lang in Self.shippedLanguages {
                guard let value = ((locs[lang] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String else { continue }
                if specifiers(value) != expected { problems.append("\(lang): \"\(key)\" → \"\(value)\"") }
            }
        }
        XCTAssertTrue(problems.isEmpty, problems.sorted().joined(separator: "\n"))
    }

    func testPlaceholderNamesAreTranslatedInTheBuiltApp() throws {
        let strings = try catalog()
        let bundle = Bundle(for: AppModel.self)
        for lang in Self.shippedLanguages {
            guard let path = bundle.path(forResource: lang, ofType: "lproj"), let lproj = Bundle(path: path) else {
                XCTFail("\(lang).lproj missing from the app bundle"); continue
            }
            for name in ["You", "Challenger", "Opponent"] {
                let compiled = lproj.localizedString(forKey: name, value: "§MISSING§", table: nil)
                let expected = (((strings[name] as? [String: Any])?["localizations"] as? [String: Any])?[lang]
                                as? [String: Any]).flatMap { ($0["stringUnit"] as? [String: Any])?["value"] as? String }
                XCTAssertNotNil(expected, "\(lang): \"\(name)\" missing from the catalog")
                XCTAssertEqual(compiled, expected, "\(lang): compiled \"\(name)\" differs from the catalog")
            }
        }
    }

    func testShownNameOnlyTranslatesPlaceholders() {
        XCTAssertEqual(Player.shownName("Riley"), "Riley")
        XCTAssertEqual(Player.shownName("you"), "you", "Matching is exact — real names are never rewritten")
        XCTAssertEqual(Player.shownName("You"), String(localized: "You"))
        XCTAssertEqual(Player.localChallenger.shownName, String(localized: "Challenger"))
        XCTAssertEqual(Player(id: "x", displayName: "Opponent").shownName, String(localized: "Opponent"))
    }
}
