import XCTest
@testable import ZapCore

/// Integrity of the committed bundled content snapshot (the offline floor
/// every install ships with). A drift here silently breaks mixed-language
/// multiplayer fairness: two devices in different languages derive the
/// question order from the *ids* and the correct answer from `correctIndex`,
/// so every translation must mirror its base pack exactly.
final class ContentIntegrityTests: XCTestCase {

    private struct Loaded { let file: String; let pack: QuestionPack }

    private func loadBundled() throws -> [Loaded] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "bundled", withExtension: nil),
                                "ZapCore must ship the bundled content snapshot")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".json") }.sorted()
        XCTAssertFalse(files.isEmpty)
        return try files.map { name in
            let data = try Data(contentsOf: dir.appendingPathComponent(name))
            do {
                return Loaded(file: name, pack: try JSONDecoder().decode(QuestionPack.self, from: data))
            } catch {
                XCTFail("\(name) does not decode as a QuestionPack: \(error)")
                throw error
            }
        }
    }

    /// "animals.pt-BR.json" → ("animals", "pt-BR"); "animals.json" → ("animals", nil)
    private func split(_ file: String) -> (category: String, language: String?) {
        let stem = String(file.dropLast(".json".count))
        guard let dot = stem.firstIndex(of: ".") else { return (stem, nil) }
        return (String(stem[..<dot]), String(stem[stem.index(after: dot)...]))
    }

    func testEveryBundledQuestionIsValidAndIdsAreUniquePerPack() throws {
        for item in try loadBundled() {
            let invalid = item.pack.questions.filter { !$0.isValid }
            XCTAssertTrue(invalid.isEmpty, "\(item.file): \(invalid.count) invalid question(s), e.g. \(invalid.first?.prompt ?? "")")
            let ids = item.pack.questions.map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "\(item.file): duplicate question ids")
            XCTAssertGreaterThanOrEqual(item.pack.questions.count, 7, "\(item.file): too few questions for one 7-round match")
            XCTAssertTrue(item.pack.questions.allSatisfy { $0.categoryID == item.pack.category.id },
                          "\(item.file): a question's categoryID disagrees with its pack")
        }
    }

    func testFileNameMatchesPackIdentity() throws {
        for item in try loadBundled() {
            let (category, language) = split(item.file)
            XCTAssertEqual(item.pack.category.id, category, "\(item.file): category id mismatch")
            XCTAssertEqual(item.pack.language, language, "\(item.file): language tag mismatch")
        }
    }

    func testEveryCategoryHasABasePackAndTranslationsMirrorIt() throws {
        let all = try loadBundled()
        let bases = Dictionary(uniqueKeysWithValues: all.filter { $0.pack.language == nil }.map { ($0.pack.category.id, $0.pack) })
        XCTAssertGreaterThanOrEqual(bases.count, 20)
        let translations = all.filter { $0.pack.language != nil }
        XCTAssertFalse(translations.isEmpty)
        for t in translations {
            guard let base = bases[t.pack.category.id] else {
                XCTFail("\(t.file) has no base (English) pack"); continue
            }
            XCTAssertEqual(t.pack.version, base.version, "\(t.file): translation version must equal base version")
            XCTAssertEqual(t.pack.questions.map(\.id), base.questions.map(\.id),
                           "\(t.file): question ids/order differ from the base pack")
            for (tq, bq) in zip(t.pack.questions, base.questions) {
                XCTAssertEqual(tq.answers.count, bq.answers.count, "\(t.file) \(tq.id): answer count differs")
                XCTAssertEqual(tq.correctIndex, bq.correctIndex, "\(t.file) \(tq.id): correctIndex differs")
                XCTAssertEqual(tq.difficulty, bq.difficulty, "\(t.file) \(tq.id): difficulty differs")
            }
            XCTAssertEqual(t.pack.category.symbol, base.category.symbol, "\(t.file): symbol differs")
            XCTAssertEqual(t.pack.category.accentHex, base.category.accentHex, "\(t.file): accent differs")
        }
    }

    func testEveryCategoryShipsTheSameLanguageSet() throws {
        let all = try loadBundled()
        var langs: [String: Set<String>] = [:]
        for item in all { langs[item.pack.category.id, default: []].insert(item.pack.language ?? "en") }
        let reference = langs.values.first ?? []
        for (cat, set) in langs {
            XCTAssertEqual(set, reference, "\(cat) ships a different language set than the other categories")
        }
        XCTAssertTrue(reference.isSuperset(of: ["en", "de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]))
    }

    func testSeededMatchIsIdenticalAcrossLanguages() throws {
        // The fairness property itself, end to end: same seed → same question
        // ids AND same correct slot after the answer shuffle, in every language.
        let all = try loadBundled()
        let byLang = Dictionary(grouping: all, by: { $0.pack.language ?? "en" })
        let seed: UInt64 = 0x5EED_2026
        for category in Set(all.map(\.pack.category.id)) {
            var reference: [(UUID, Int)]?
            for (_, items) in byLang {
                guard let p = items.first(where: { $0.pack.category.id == category })?.pack else { continue }
                let qs = QuestionBank(packs: [p]).matchQuestions(categoryID: category, seed: seed, count: 7)
                let sig = qs.map { ($0.id, $0.correctIndex) }
                if let reference {
                    XCTAssertEqual(sig.map(\.0), reference.map(\.0), "\(category): order differs across languages")
                    XCTAssertEqual(sig.map(\.1), reference.map(\.1), "\(category): correct slot differs across languages")
                } else {
                    reference = sig
                }
            }
        }
    }
}
