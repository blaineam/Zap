import Foundation

/// The one small seam between "what a player owns" and "what the app unlocks".
///
/// Zap gates its optional category packs through ``PackStore``. Its own
/// one-time packs and the free pick are one source; the Player Won
/// subscription (shared `MillerSuite` package) plugs in as another
/// ``PackEntitlementSource``: any active source unlocks every pack.
protocol PackEntitlementSource: Sendable {
    /// Cheap, offline-safe answer; may be a cached value.
    var isActive: Bool { get }
}

/// A source that is never active.
struct NoBundleEntitlement: PackEntitlementSource {
    var isActive: Bool { false }
}
