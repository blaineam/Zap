import SpriteKit
import UIKit

/// A transparent, slow ambient particle field for the main menu — electric
/// sparks drifting upward plus an occasional faint distant bolt flash. Purely
/// decorative; runs behind the menu content.
final class MenuAmbianceScene: SKScene {

    private var sparkEmitters: [SKEmitterNode] = []

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMove(to view: SKView) {
        view.allowsTransparency = true
        backgroundColor = .clear
        isUserInteractionEnabled = false
        removeAllChildren()
        sparkEmitters.removeAll()
        #if DEBUG
        // UI tests: no particles or scheduled bolts — keeps the app idle.
        if UITestMode.isActive { isPaused = true; return }
        #endif
        addSparks(color: SKColor(red: 1.0, green: 0.83, blue: 0.1, alpha: 1), rate: 3.5)   // gold
        addSparks(color: SKColor(red: 0.12, green: 0.71, blue: 1.0, alpha: 1), rate: 3.0)  // blue
        scheduleBolts()
    }

    /// With `.resizeFill` the scene size tracks the hosting view (Split View /
    /// Stage Manager / iPadOS windowing). The spark emitters were positioned
    /// for the original size, so re-span them across the new width.
    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        for e in sparkEmitters {
            e.position = CGPoint(x: size.width / 2, y: -20)
            e.particlePositionRange = CGVector(dx: size.width * 1.1, dy: 0)
        }
    }

    private func addSparks(color: SKColor, rate: CGFloat) {
        let e = SKEmitterNode()
        e.particleTexture = Self.spark
        e.position = CGPoint(x: size.width / 2, y: -20)
        e.particlePositionRange = CGVector(dx: size.width * 1.1, dy: 0)
        e.particleBirthRate = rate
        e.particleLifetime = 9
        e.particleLifetimeRange = 3
        e.emissionAngle = .pi / 2
        e.emissionAngleRange = 0.5
        e.particleSpeed = 38
        e.particleSpeedRange = 28
        e.yAcceleration = 5
        e.particleAlpha = 0.45
        e.particleAlphaRange = 0.3
        e.particleAlphaSpeed = -0.045
        e.particleScale = 0.16
        e.particleScaleRange = 0.12
        e.particleScaleSpeed = -0.008
        e.particleColor = color
        e.particleColorBlendFactor = 1
        e.particleBlendMode = .add
        e.advanceSimulationTime(8) // start with a populated field, not empty
        addChild(e)
        sparkEmitters.append(e)
    }

    private func scheduleBolts() {
        let flash = SKAction.run { [weak self] in self?.distantBolt() }
        let wait = SKAction.wait(forDuration: 5.0, withRange: 4.0)
        run(.repeatForever(.sequence([wait, flash])))
    }

    /// A faint, quick lightning streak in the upper background.
    private func distantBolt() {
        let startX = CGFloat.random(in: 0...size.width)
        let path = CGMutablePath()
        var pt = CGPoint(x: startX, y: size.height + 10)
        path.move(to: pt)
        let steps = 7
        for i in 1...steps {
            pt = CGPoint(x: startX + .random(in: -50...50),
                         y: size.height - CGFloat(i) / CGFloat(steps) * size.height * 0.45)
            path.addLine(to: pt)
        }
        let bolt = SKShapeNode(path: path)
        bolt.strokeColor = SKColor(red: 0.7, green: 0.85, blue: 1.0, alpha: 1)
        bolt.lineWidth = 2
        bolt.glowWidth = 6
        bolt.alpha = 0
        bolt.blendMode = .add
        bolt.lineCap = .round
        addChild(bolt)
        bolt.run(.sequence([
            .fadeAlpha(to: 0.5, duration: 0.06),
            .fadeAlpha(to: 0.0, duration: 0.22),
            .removeFromParent()
        ]))
    }

    private static let spark: SKTexture = {
        let dim = 16
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: dim, height: dim))
        let image = renderer.image { ctx in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: dim / 2, y: dim / 2), startRadius: 0,
                                             endCenter: CGPoint(x: dim / 2, y: dim / 2), endRadius: CGFloat(dim) / 2, options: [])
        }
        return SKTexture(image: image)
    }()
}
