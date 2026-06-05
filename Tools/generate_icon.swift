// Renders the Zap app icon — an electric lightning bolt bursting with energy
// on a storm-gradient field — at the requested size and writes a PNG to
// argv[1]. Optional argv[2]/argv[3] = width/height (defaults to 1024 square;
// pass a 4:3 size for the iMessage icon). Run with `swift`.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let W = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 1024 : 1024
let H = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3]) ?? W : W
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("ctx") }

let w = CGFloat(W), h = CGFloat(H)
let minDim = min(w, h)
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}
// Design space → canvas (y up, flipped for CG which is y up already in bitmap).
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }

// 1. Storm background — diagonal multi-stop gradient.
let bg = CGGradient(colorsSpace: cs, colors: [
    rgb(0.05, 0.07, 0.18), rgb(0.10, 0.07, 0.27), rgb(0.18, 0.09, 0.42)
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

// 2. Corner energy glows (additive).
func radial(_ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
    let g = CGGradient(colorsSpace: cs, colors: [color, color.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    ctx.saveGState(); ctx.setBlendMode(.plusLighter)
    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
}
radial(p(0.16, 0.86), minDim * 0.58, rgb(0.16, 0.60, 1.0, 0.55))   // electric blue, top-left
radial(p(0.86, 0.16), minDim * 0.54, rgb(0.66, 0.32, 1.0, 0.48))   // purple, bottom-right
radial(p(0.50, 0.54), minDim * 0.60, rgb(1.0, 0.86, 0.12, 0.78))   // golden core behind bolt

// 3. Electric forks radiating from the center (thin jagged arcs).
func fork(angle: CGFloat, length: CGFloat, segments: Int, jitter: CGFloat, width: CGFloat, color: CGColor) {
    let start = p(0.5, 0.52)
    var pt = start
    let path = CGMutablePath(); path.move(to: pt)
    for i in 1...segments {
        let frac = CGFloat(i) / CGFloat(segments)
        let base = CGPoint(x: start.x + cos(angle) * length * frac, y: start.y + sin(angle) * length * frac)
        let perp = angle + .pi / 2
        let off = (i % 2 == 0 ? 1 : -1) * jitter * minDim * (1 - frac)
        pt = CGPoint(x: base.x + cos(perp) * off, y: base.y + sin(perp) * off)
        path.addLine(to: pt)
    }
    ctx.saveGState(); ctx.setBlendMode(.plusLighter)
    ctx.addPath(path); ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.setLineCap(.round); ctx.strokePath()
    ctx.restoreGState()
}
// Subtle — just enough to suggest crackle; kept faint so it doesn't read as
// noise at small home-screen sizes.
for a in stride(from: 0.0, to: Double.pi * 2, by: Double.pi / 3) {
    fork(angle: CGFloat(a) + 0.25, length: minDim * 0.40, segments: 5,
         jitter: 0.016, width: minDim * 0.005, color: rgb(0.65, 0.88, 1.0, 0.22))
}

// 4. The bolt — bold zig-zag silhouette (large, fills most of the canvas).
let bolt = [p(0.62, 0.92), p(0.26, 0.515), p(0.46, 0.515), p(0.38, 0.07),
            p(0.74, 0.515), p(0.54, 0.515)]
let boltPath = CGMutablePath()
boltPath.move(to: bolt[0]); for q in bolt.dropFirst() { boltPath.addLine(to: q) }; boltPath.closeSubpath()

// 4a. Outer glow via shadow.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: minDim * 0.05, color: rgb(1.0, 0.83, 0.1, 0.9))
ctx.addPath(boltPath); ctx.setFillColor(rgb(1.0, 0.86, 0.2)); ctx.fillPath()
ctx.restoreGState()

// 4b. Gradient fill (bright top → amber bottom).
ctx.saveGState()
ctx.addPath(boltPath); ctx.clip()
let boltGrad = CGGradient(colorsSpace: cs, colors: [
    rgb(1.0, 0.95, 0.45), rgb(1.0, 0.82, 0.15), rgb(1.0, 0.62, 0.05)
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(boltGrad, start: p(0.4, 0.9), end: p(0.5, 0.1), options: [])
ctx.restoreGState()

// 4c. Dark outline for pop.
ctx.addPath(boltPath); ctx.setStrokeColor(rgb(0.35, 0.16, 0.0, 0.85))
ctx.setLineWidth(minDim * 0.012); ctx.setLineJoin(.round); ctx.strokePath()

// 4d. White highlight along the upper-left edge.
let hi = CGMutablePath(); hi.move(to: bolt[0]); hi.addLine(to: bolt[1]); hi.addLine(to: bolt[2])
ctx.saveGState(); ctx.setBlendMode(.plusLighter)
ctx.addPath(hi); ctx.setStrokeColor(rgb(1, 1, 1, 0.55)); ctx.setLineWidth(minDim * 0.012)
ctx.setLineCap(.round); ctx.strokePath()
ctx.restoreGState()

// 5. Sparks — small additive dots near the bolt tips.
func spark(_ at: CGPoint, _ r: CGFloat, _ a: Double) {
    let g = CGGradient(colorsSpace: cs, colors: [rgb(1, 1, 1, a), rgb(1, 0.9, 0.4, 0)] as CFArray, locations: [0, 1])!
    ctx.saveGState(); ctx.setBlendMode(.plusLighter)
    ctx.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: r, options: [])
    ctx.restoreGState()
}
spark(p(0.40, 0.11), minDim * 0.05, 0.9)
spark(p(0.61, 0.89), minDim * 0.04, 0.8)
spark(p(0.24, 0.66), minDim * 0.03, 0.7)
spark(p(0.78, 0.40), minDim * 0.028, 0.6)
spark(p(0.66, 0.72), minDim * 0.022, 0.5)

guard let image = ctx.makeImage() else { fatalError("image") }
guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL,
                                                 UTType.png.identifier as CFString, 1, nil) else { fatalError("dest") }
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(outPath) (\(W)x\(H))")
