import SpriteKit
import UIKit

/// A transparent SpriteKit overlay that renders Zap's signature electric
/// effects on top of the SwiftUI game UI: forked lightning bolts, spark
/// bursts on a correct answer, and a red static shudder on a wrong one.
/// Everything is generated procedurally — no frame-sequence PNGs — so it
/// scales to any device and ships with zero art assets.
final class ZapEffectsScene: SKScene {

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
        view?.allowsTransparency = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func didMove(to view: SKView) {
        view.allowsTransparency = true
        view.backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    // MARK: - Public effects

    /// Fire a forked lightning bolt from a random top edge to `point`, with a
    /// burst of sparks where it lands. `color` tints the strike + sparks.
    func strike(to point: CGPoint, color: SKColor) {
        let origin = CGPoint(x: CGFloat.random(in: 0...size.width), y: size.height + 20)
        let bolt = lightningNode(from: origin, to: point, color: color)
        addChild(bolt)
        bolt.run(.sequence([
            .wait(forDuration: 0.08),
            .fadeOut(withDuration: 0.18),
            .removeFromParent()
        ]))
        sparkBurst(at: point, color: color)
        flash(color: color, alpha: 0.18)
    }

    /// Celebratory multi-fork burst for a correct answer.
    func correct(at point: CGPoint, color: SKColor) {
        for _ in 0..<3 { strike(to: point, color: color) }
        sparkBurst(at: point, color: color, count: 60, speed: 320)
    }

    /// Red static shudder for a wrong answer — no clean bolt, just noisy
    /// short arcs and a red flash.
    func wrong(at point: CGPoint) {
        let red = SKColor(red: 1, green: 0.21, blue: 0.37, alpha: 1)
        for _ in 0..<6 {
            let jitter = CGPoint(x: point.x + .random(in: -40...40), y: point.y + .random(in: -40...40))
            let arc = lightningNode(from: point, to: jitter, color: red, segments: 5)
            addChild(arc)
            arc.run(.sequence([.fadeOut(withDuration: 0.14), .removeFromParent()]))
        }
        flash(color: red, alpha: 0.22)
    }

    // MARK: - Building blocks

    private func lightningNode(from a: CGPoint, to b: CGPoint, color: SKColor, segments: Int = 12) -> SKNode {
        let path = CGMutablePath()
        path.move(to: a)
        let dx = (b.x - a.x) / CGFloat(segments)
        let dy = (b.y - a.y) / CGFloat(segments)
        for i in 1..<segments {
            let jitter = CGFloat(segments - i) / CGFloat(segments) * 26
            let p = CGPoint(
                x: a.x + dx * CGFloat(i) + .random(in: -jitter...jitter),
                y: a.y + dy * CGFloat(i) + .random(in: -jitter...jitter)
            )
            path.addLine(to: p)
        }
        path.addLine(to: b)

        let container = SKNode()
        // Outer glow (wide, translucent) + bright core for a neon look.
        let glow = SKShapeNode(path: path)
        glow.strokeColor = color
        glow.lineWidth = 9
        glow.alpha = 0.35
        glow.lineCap = .round
        glow.glowWidth = 8
        let core = SKShapeNode(path: path)
        core.strokeColor = .white
        core.lineWidth = 2.5
        core.lineCap = .round
        core.glowWidth = 2
        container.addChild(glow)
        container.addChild(core)
        return container
    }

    private func sparkBurst(at point: CGPoint, color: SKColor, count: Int = 36, speed: CGFloat = 220) {
        let emitter = SKEmitterNode()
        emitter.particleTexture = Self.sparkTexture
        emitter.position = point
        emitter.numParticlesToEmit = count
        emitter.particleBirthRate = 4000
        emitter.particleLifetime = 0.5
        emitter.particleLifetimeRange = 0.3
        emitter.emissionAngleRange = .pi * 2
        emitter.particleSpeed = speed
        emitter.particleSpeedRange = speed * 0.6
        emitter.particleAlpha = 1
        emitter.particleAlphaSpeed = -2.0
        emitter.particleScale = 0.35
        emitter.particleScaleRange = 0.25
        emitter.particleScaleSpeed = -0.4
        emitter.particleColor = color
        emitter.particleColorBlendFactor = 1
        emitter.particleBlendMode = .add
        emitter.yAcceleration = -300
        addChild(emitter)
        emitter.run(.sequence([.wait(forDuration: 1.0), .removeFromParent()]))
    }

    private func flash(color: SKColor, alpha: CGFloat) {
        let node = SKSpriteNode(color: color, size: size)
        node.position = CGPoint(x: size.width / 2, y: size.height / 2)
        node.alpha = 0
        node.blendMode = .add
        addChild(node)
        node.run(.sequence([
            .fadeAlpha(to: alpha, duration: 0.05),
            .fadeOut(withDuration: 0.25),
            .removeFromParent()
        ]))
    }

    /// A soft round spark texture, generated once and reused.
    private static let sparkTexture: SKTexture = {
        let dim = 16
        let size = CGSize(width: dim, height: dim)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(
                gradient,
                startCenter: CGPoint(x: dim / 2, y: dim / 2), startRadius: 0,
                endCenter: CGPoint(x: dim / 2, y: dim / 2), endRadius: CGFloat(dim) / 2,
                options: []
            )
        }
        return SKTexture(image: image)
    }()
}
