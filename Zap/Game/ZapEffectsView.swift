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
