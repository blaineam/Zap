import Foundation
import ZapCore

/// App Group bridge + anti-tamper for Zap's iMessage matches. Shared between
/// the host app and the ZapMessages extension so both use identical keys.
///
/// **App Group setup required.** Both the `Zap` target and the `ZapMessages`
/// extension must enable App Group `group.com.blainemiller.zap` in Signing &
/// Capabilities and list it in their `.entitlements`. Without it
/// `UserDefaults(suiteName:)` is nil and the bridge no-ops.
public enum IMessageMatchBridge {
    public static let appGroupID = "group.com.blainemiller.zap"
    private static let pendingKey = "zap.pendingOutgoingTurn"

    /// Test seam: when set, every bridge read/write goes to this suite instead
    /// of the App Group / standard defaults. Never set in production.
    static var defaultsOverride: UserDefaults?

    private static var shared: UserDefaults? {
        if let defaultsOverride { return defaultsOverride }
        // Prefer the shared App Group suite so the host app and extension share
        // state. Fall back to the process's own standard defaults so the
        // per-match anti-tamper / turn-lock STILL persists when the App Group
        // isn't configured — the lock only needs within-process persistence,
        // and silently no-op'ing here is what let a player re-take their turn.
        return UserDefaults(suiteName: appGroupID) ?? UserDefaults.standard
    }

    public static func savePendingTurn(_ match: Match) {
        guard let defaults = shared, let data = try? JSONEncoder().encode(match) else { return }
        defaults.set(data, forKey: pendingKey)
    }

    public static func loadPendingTurn() -> Match? {
        guard let defaults = shared, let data = defaults.data(forKey: pendingKey),
              let match = try? JSONDecoder().decode(Match.self, from: data) else { return nil }
        return match
    }

    public static func clearPendingTurn() { shared?.removeObject(forKey: pendingKey) }

    // MARK: - Tamper-resistant per-match progress

    /// Monotonic turn counter — total answers across both players.
    public static func progress(in match: Match) -> Int { match.totalAnswers }

    private static func progressKey(_ id: UUID) -> String { "zap.matchProgress.\(id.uuidString)" }
    private static func snapshotKey(_ id: UUID) -> String { "zap.matchSnapshot.\(id.uuidString)" }

    public static func recordMatchProgress(_ match: Match) {
        guard let defaults = shared else { return }
        let p = progress(in: match)
        if p > defaults.integer(forKey: progressKey(match.id)) {
            defaults.set(p, forKey: progressKey(match.id))
            if let data = try? JSONEncoder().encode(match) { defaults.set(data, forKey: snapshotKey(match.id)) }
        }
    }

    /// Reject a replayed/regressed bubble: if the incoming match has fewer
    /// answers than the newest snapshot we stored, return the snapshot instead.
    public static func resolveIncomingMatch(_ incoming: Match) -> Match {
        guard let defaults = shared else { return incoming }
        if progress(in: incoming) >= defaults.integer(forKey: progressKey(incoming.id)) { return incoming }
        if let data = defaults.data(forKey: snapshotKey(incoming.id)),
           let cached = try? JSONDecoder().decode(Match.self, from: data) { return cached }
        return incoming
    }
}

public extension UUID {
    /// Deterministic rematch id so concurrent rematches converge on one match.
    static func deterministicRematchID(from priorId: UUID) -> UUID {
        let seed = "\(priorId.uuidString)-zap-rematch-v1"
        let bytes = [UInt8](seed.utf8)
        var hashed = [UInt8](repeating: 0, count: 16)
        for (i, b) in bytes.enumerated() {
            hashed[i & 0x0F] = hashed[i & 0x0F] &+ b &+ UInt8(i & 0xFF)
            hashed[i & 0x0F] ^= UInt8((Int(b) &* 31) & 0xFF)
        }
        hashed[6] = (hashed[6] & 0x0F) | 0x40
        hashed[8] = (hashed[8] & 0x3F) | 0x80
        return NSUUID(uuidBytes: hashed) as UUID
    }
}
