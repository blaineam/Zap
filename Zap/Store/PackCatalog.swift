//
//  PackCatalog.swift
//  Zap
//
//  Optional category packs. Zap's core is free: nine broad categories (General
//  Knowledge among them) never cost anything, and every mode, rule, score,
//  achievement and leaderboard is free. The other eighteen categories are sold
//  as five themed packs, each a one-time non-consumable at $1.99, and every
//  player also gets ONE pack of their choice free.
//
//  Zap is a FREE app, so there is no grandfathering: nobody is recognised by
//  an old install. A category the catalog does not know about (new over-the-air
//  content, a fixture) is free: this file only ever LOCKS what it names.
//
//  Multiplayer (owner rule): a pack is checked only when a game is CREATED,
//  by the player who picks the category. An invited player never needs it.
//

import Foundation

struct CategoryPack: Identifiable, Equatable, Sendable {
    let slug: String
    let categoryIDs: [String]
    let symbol: String

    var id: String { slug }

    /// App Store product id, `com.blainemiller.zap.pack.<slug>`.
    var productID: String { "com.blainemiller.zap.pack.\(slug)" }

    var title: String {
        switch slug {
        case "teamsports": String(localized: "Team Sports")
        case "sportswheels": String(localized: "Sports & Wheels")
        case "popculture": String(localized: "Pop Culture")
        case "gamestech": String(localized: "Games & Tech")
        case "legends": String(localized: "Legends & Lore")
        default: slug
        }
    }
}

struct PackCatalog: Sendable {
    var packs: [CategoryPack]

    /// The categories that are always free (documentation and a test; the rule
    /// itself is "free unless a pack names it").
    static let freeCategoryIDs: [String] = [
        "general", "science", "history", "geography", "music",
        "entertainment", "animals", "books", "math",
    ]

    static let live = PackCatalog(packs: [
        CategoryPack(slug: "teamsports", categoryIDs: ["soccer", "football", "baseball", "basketball"], symbol: "sportscourt.fill"),
        CategoryPack(slug: "sportswheels", categoryIDs: ["sports", "hockey", "olympics", "vehicles"], symbol: "figure.run"),
        CategoryPack(slug: "popculture", categoryIDs: ["anime", "comics", "cartoons", "television"], symbol: "sparkles.tv.fill"),
        CategoryPack(slug: "gamestech", categoryIDs: ["videogames", "boardgames", "computers"], symbol: "gamecontroller.fill"),
        CategoryPack(slug: "legends", categoryIDs: ["bible", "mythology", "celebrities"], symbol: "books.vertical.fill"),
    ])

    var productIDs: [String] { packs.map(\.productID) }

    func pack(containing categoryID: String) -> CategoryPack? {
        packs.first { $0.categoryIDs.contains(categoryID) }
    }

    func pack(slug: String) -> CategoryPack? { packs.first { $0.slug == slug } }

    func pack(productID: String) -> CategoryPack? { packs.first { $0.productID == productID } }

    func isFree(_ categoryID: String) -> Bool { pack(containing: categoryID) == nil }

    /// Free, owned, the free pick, or covered by a bundle (Player Won).
    func isUnlocked(_ categoryID: String, owned: Set<String>, freePick: String?, bundleActive: Bool) -> Bool {
        guard let pack = pack(containing: categoryID) else { return true }
        return bundleActive || owned.contains(pack.slug) || freePick == pack.slug
    }
}
