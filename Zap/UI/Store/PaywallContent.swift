//
//  PaywallContent.swift
//  Zap!
//
//  What Zap!'s paywall shows. Buying stays in the app's own store.
//

import SwiftUI
import MillerSuite

extension SuiteShowcaseStyle {
    static let zap = SuiteShowcaseStyle(always: .dark, SuiteTheme(background: ["#0A0A35", "#1B1270"], surface: "#1E1A6E", surfaceStroke: "#3E3A82", accent: ["#1C5FE0", "#8A35E0"],
                                  textPrimary: "#ffffff", textSecondary: "#C2C6F5", titleDesign: .rounded))
}

extension SuiteShowcaseContent {
    /// - Parameters:
    ///   - thanks: takes the place of the "free for everyone" line, for example for someone who bought the app before it went free.
    ///   - freePick: only for an app that gives one pack away, and only until it is used.
    @MainActor static func zap(thanks: String? = nil, freePick: FreePick? = nil) -> SuiteShowcaseContent {
        func picture(_ name: String, from: CGFloat = 520) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide", from: from)) }
        func pack(_ id: String, _ title: String, _ picture: String) -> Pack { Pack(productID: id, title: title, art: AnyViewBox(SuiteFill(Image("Paywall-\(picture)")).overlay { PaywallEmojiLayer(picture: "Paywall-\(picture)") })) }
        return SuiteShowcaseContent(
            appName: "Zap!",
            headline: String(localized: "Eighteen more\nways to win"),
            subheadline: String(localized: "New categories for every duel. Friends you invite join free."),
            hero: picture("hero"),
            sections: [
                .card(.init(title: String(localized: "Pop Culture"),
                            detail: String(localized: "Anime and manga, comics, cartoons and television."), prices: [.init("com.blainemiller.zap.pack.popculture")],
                            artHeight: 200, art: picture("pop-culture"))),
                .grid(title: String(localized: "Pick a pack"), detail: String(localized: "Three or four new categories in each."), packs: [
                    pack("com.blainemiller.zap.pack.teamsports", String(localized: "Team Sports"), "pack-teamsports"),
                    pack("com.blainemiller.zap.pack.sportswheels", String(localized: "Sports & Wheels"), "pack-sportswheels"),
                    pack("com.blainemiller.zap.pack.gamestech", String(localized: "Games & Tech"), "pack-gamestech"),
                    pack("com.blainemiller.zap.pack.legends", String(localized: "Legends & Lore"), "pack-legends")
                ]),
            ],
            featured: ["com.blainemiller.zap.pack.popculture", "com.blainemiller.zap.pack.teamsports", "com.blainemiller.zap.pack.gamestech"],
            preselected: "com.blainemiller.zap.pack.popculture",
            bundlesTitle: String(localized: "Or unlock every game I make"),
            bundles: [
                .init(tier: .playerWon, title: String(localized: "Player Won"), detail: String(localized: "Zap! and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.playerWon, own: "com.blainemiller.zap", colors: [Color(red: 1.000, green: 0.357, blue: 0.553), Color(red: 0.478, green: 0.169, blue: 0.878)]))),
                .init(tier: .ultimate, title: String(localized: "Ultimate"), detail: String(localized: "Every app and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.ultimate, own: "com.blainemiller.zap", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.627, green: 0.169, blue: 0.878)]))),
            ],
            freeNote: thanks ?? String(localized: "Free for everyone: every mode, nine categories, and one pack you choose."),
            freePick: freePick,
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            privacyURL: URL(string: "https://wemiller.com/privacy/")!)
    }
}
