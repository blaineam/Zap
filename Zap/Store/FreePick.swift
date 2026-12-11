//
//  FreePick.swift
//  Zap
//
//  Every player may claim ONE category pack free, once, and it is never
//  changed after. The claim is local entitlement only (no StoreKit product).
//  It is written to the keychain (survives reinstall) and to iCloud
//  key-value storage (follows the player to other devices); whichever holds
//  it wins, and the other is healed from it.
//

import Foundation
import Security

protocol FreePickBacking: Sendable {
    func read() -> String?
    func write(_ slug: String)
}

struct KeychainFreePick: FreePickBacking {
    var service = "com.blainemiller.zap.freepack"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "claim"]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ slug: String) {
        let data = Data(slug.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

struct CloudFreePick: FreePickBacking {
    static let key = "zap.freePack"

    func read() -> String? { NSUbiquitousKeyValueStore.default.string(forKey: Self.key) }

    func write(_ slug: String) {
        NSUbiquitousKeyValueStore.default.set(slug, forKey: Self.key)
        NSUbiquitousKeyValueStore.default.synchronize()
    }
}

/// Test double and hermetic-UI backing.
final class MemoryFreePick: FreePickBacking, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ value: String? = nil) { self.value = value }
    func read() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func write(_ slug: String) { lock.lock(); value = slug; lock.unlock() }
}

struct FreePick: Sendable {
    let backings: [any FreePickBacking]
    let catalog: PackCatalog

    /// The claimed pack, if any. A slug that is no longer in the catalog is ignored.
    /// Backings are searched in order; any that is missing the claim is healed.
    func current() -> String? {
        let found = backings.compactMap { $0.read() }.first { catalog.pack(slug: $0) != nil }
        if let found {
            for b in backings where b.read() != found { b.write(found) }
        }
        return found
    }

    /// One-time claim. Returns false when a pack was already claimed or the slug is unknown.
    @discardableResult
    func claim(_ slug: String) -> Bool {
        guard catalog.pack(slug: slug) != nil, current() == nil else { return false }
        for b in backings { b.write(slug) }
        return true
    }
}
