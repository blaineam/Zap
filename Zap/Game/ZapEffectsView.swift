import SwiftUI
import SpriteKit

/// SwiftUI host for the procedural `ZapEffectsScene`, plus a controller that
/// game screens use to fire effects. Drop `ZapEffectsView(controller:)` as a
/// full-screen overlay (`.allowsHitTesting(false)`) and call
/// `controller.correct()` / `.wrong()` / `.zap()` from your view logic.
@MainActor
final class ZapEffectsController: ObservableObject {
    /// Retained scene the SpriteView renders. Recreated on size change.
    fileprivate let scene = ZapEffectsScene(size: CGSize(width: 390, height: 844))

    func resize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        scene.size = size
    }

    private var center: CGPoint { CGPoint(x: scene.size.width / 2, y: scene.size.height * 0.62) }

    func correct(color: Color = ZapTheme.voltYellow) {
        scene.correct(at: center, color: SKColor(color))
    }
    func wrong() {
        scene.wrong(at: center)
    }
    func zap(color: Color = ZapTheme.voltBlue) {
        scene.strike(to: center, color: SKColor(color))
    }

    /// Strike a SPECIFIC point given in SwiftUI global (screen) coordinates —
    /// used to land the bolt directly on the Zap card the player drew. Converts
    /// to the scene's bottom-left origin and adds an impact burst at the hit.
    func zapStrike(atGlobal point: CGPoint, color: Color = ZapTheme.voltYellow) {
        let p = CGPoint(x: point.x, y: scene.size.height - point.y)
        scene.strike(to: p, color: SKColor(color))
        scene.correct(at: p, color: SKColor(color))
    }

    /// Dramatic multi-fork strike aimed at the logo (upper third) for the
    /// tap-the-bolt easter egg. Randomized each call, so every tap differs.
    func strikeLogo() {
        let pt = CGPoint(x: scene.size.width / 2, y: scene.size.height * 0.74)
        scene.correct(at: pt, color: SKColor(ZapTheme.voltYellow))
        scene.strike(to: pt, color: SKColor(ZapTheme.voltBlue))
    }
}

struct ZapEffectsView: View {
    @ObservedObject var controller: ZapEffectsController

    var body: some View {
        GeometryReader { geo in
            SpriteView(scene: controller.scene, options: [.allowsTransparency])
                .background(Color.clear)
                .onAppear { controller.resize(geo.size) }
                .onChange(of: geo.size) { _, newValue in controller.resize(newValue) }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}
