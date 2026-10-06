import SwiftUI

#if DEBUG
/// UI-test mode — DEBUG builds only, compiled out of Release entirely.
///
/// Active when the ZapUITests suite launches the app with `-UITestMode YES`
/// (always passed with a value: a bare `-flag` would swallow the next
/// argument into NSArgumentDomain and break `-zapScene <name>`). In this mode
/// the app runs against a fixture question bank with no network, a stubbed
/// Game Center player, cleared defaults, no music, no animations and a fixed
/// match seed — see `UITestFixtures` (app target) for the wiring.
///
/// Options (all optional):
///   -UITestGameCenter signedIn|signedOut   stub sign-in state (default signedOut)
///   -UITestSeed <UInt64>                   match seed (default 0xCAFE)
///   -UITestRevealSeconds <s>               hold transient states (answer reveal,
///                                          Zap bust) for <s> seconds instead of
///                                          1.4s / 1.1s — longer to assert them,
///                                          shorter to play whole matches fast
///
/// Lives in Shared/ because views compiled into the ZapMessages extension too
/// (CardDrawView, MatchResultView, MenuAmbianceScene) reference it; there it
/// is simply never active.
enum UITestMode {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-UITestMode")

    static var seed: UInt64 { value(after: "-UITestSeed").flatMap { UInt64($0) } ?? 0xCAFE }
    static var gameCenterSignedIn: Bool { value(after: "-UITestGameCenter") == "signedIn" }
    /// Override for how long transient states (reveal, bust) hold; nil keeps
    /// the production timing.
    static var revealSeconds: TimeInterval? {
        guard isActive else { return nil }
        return value(after: "-UITestRevealSeconds").flatMap { TimeInterval($0) }
    }

    private static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}
#endif

extension View {
    /// Exposes `value` as the accessibility value, ONLY while UI-test mode is
    /// active, so tests can read state that is otherwise conveyed by colour
    /// alone (revealed answer, flipped card, selected category). A no-op in
    /// normal runs and compiled away in Release — VoiceOver output unchanged.
    @ViewBuilder
    func uiTestValue(_ value: @autoclosure () -> String) -> some View {
        #if DEBUG
        if UITestMode.isActive {
            accessibilityValue(Text(verbatim: value()))
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Makes a tap-gesture view (e.g. a draw card) a single addressable
    /// accessibility element with `id`, ONLY in UI-test mode. Elsewhere it
    /// just carries the identifier — no change to the accessibility tree.
    @ViewBuilder
    func uiTestElement(_ id: String) -> some View {
        #if DEBUG
        if UITestMode.isActive {
            accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(id)
        } else {
            accessibilityIdentifier(id)
        }
        #else
        accessibilityIdentifier(id)
        #endif
    }

    /// Turns every SwiftUI animation off in UI-test mode (repeatForever pulses,
    /// springs) so XCUITest's idle waits settle immediately. No-op otherwise.
    @ViewBuilder
    func uiTestDisablesAnimations() -> some View {
        #if DEBUG
        if UITestMode.isActive {
            transaction { $0.disablesAnimations = true; $0.animation = nil }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
