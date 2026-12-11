import Foundation

/// A tiny one-way mirror of "which packs are unlocked", written by the app and
/// read by the iMessage extension. The extension is a separate bundle id and
/// cannot see the app's StoreKit state, so it locks pack categories from this.
/// Absent (the app has not run yet) means nothing beyond the free categories,
/// never the other way around. Only slugs are shared; no purchase data.
enum PackAccessMirror {
    static let key = "zap.packs.unlockedSlugs"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: IMessageMatchBridge.appGroupID) ?? .standard
    }

    static func publish(unlockedSlugs: Set<String>, to defaults: UserDefaults? = nil) {
        (defaults ?? Self.defaults).set(unlockedSlugs.sorted(), forKey: key)
    }

    static func unlockedSlugs(from defaults: UserDefaults? = nil) -> Set<String> {
        Set((defaults ?? Self.defaults).stringArray(forKey: key) ?? [])
    }

    /// Category ids of `categoryIDs` that are locked for this player right now.
    static func lockedCategoryIDs(in categoryIDs: [String], catalog: PackCatalog,
                                  from defaults: UserDefaults? = nil) -> Set<String> {
        let slugs = unlockedSlugs(from: defaults)
        return Set(categoryIDs.filter {
            !catalog.isUnlocked($0, owned: slugs, freePick: nil, bundleActive: false)
        })
    }
}
