// Renders a 512×512 Game Center badge: a distinct SF Symbol glyph for the
// specific leaderboard/achievement, set on the Zap storm gradient with an
// accent-coloured glow ring. Writes a PNG to argv[1].
//   argv[1] = out path
//   argv[2] = accent hex (default FFD400)
//   argv[3] = SF Symbol name (optional; falls back to the Zap bolt)
//
// Using a per-badge symbol gives every achievement unique, on-theme artwork
// while the shared storm frame keeps the set cohesive.
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "gc.png"
let accentHex = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "FFD400"
let symbolName = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : ""
let dim = 512
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: dim, height: dim, bitsPerComponent: 8, bytesPerRow: 0,
                          space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError() }
let d = CGFloat(dim)

func hex(_ s: String, _ a: Double = 1) -> CGColor {
    var v: UInt64 = 0; Scanner(string: s).scanHexInt64(&v)
    return CGColor(red: Double((v >> 16) & 0xFF)/255, green: Double((v >> 8) & 0xFF)/255, blue: Double(v & 0xFF)/255, alpha: a)
}
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * d, y: (1 - y) * d) }
let accent = hex(accentHex)

// Storm background.
let bg = CGGradient(colorsSpace: cs, colors: [hex("0B1026"), hex("1A1340"), hex("2A1A5A")] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: d), end: CGPoint(x: d, y: 0), options: [])

// Accent core glow.
func radial(_ c: CGPoint, _ r: CGFloat, _ color: CGColor) {
    let g = CGGradient(colorsSpace: cs, colors: [color, color.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    ctx.saveGState(); ctx.setBlendMode(.plusLighter)
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
    ctx.restoreGState()
}
radial(CGPoint(x: d/2, y: d/2), d * 0.5, accent.copy(alpha: 0.5)!)

// Accent ring.
ctx.saveGState(); ctx.setBlendMode(.plusLighter)
ctx.setStrokeColor(accent.copy(alpha: 0.9)!); ctx.setLineWidth(d * 0.03)
ctx.addArc(center: CGPoint(x: d/2, y: d/2), radius: d * 0.4, startAngle: 0, endAngle: .pi*2, clockwise: false)
ctx.strokePath(); ctx.restoreGState()

/// Draw the Zap bolt (fallback when no symbol is supplied).
func drawBolt() {
    let bolt = [pt(0.60, 0.86), pt(0.30, 0.50), pt(0.47, 0.50), pt(0.40, 0.14), pt(0.70, 0.50), pt(0.53, 0.50)]
    let path = CGMutablePath(); path.move(to: bolt[0]); for p in bolt.dropFirst() { path.addLine(to: p) }; path.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: d * 0.05, color: hex("FFD400", 0.9))
    ctx.addPath(path); ctx.setFillColor(hex("FFD400")); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let bg2 = CGGradient(colorsSpace: cs, colors: [hex("FFF06A"), hex("FFD215"), hex("FF9F0A")] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg2, start: pt(0.4, 0.86), end: pt(0.5, 0.14), options: [])
    ctx.restoreGState()
    ctx.addPath(path); ctx.setStrokeColor(hex("5A2E00", 0.85)); ctx.setLineWidth(d * 0.012); ctx.setLineJoin(.round); ctx.strokePath()
}

/// Render an SF Symbol glyph, tinted near-white with an accent glow, centred.
func drawSymbol(_ name: String) -> Bool {
    let conf = NSImage.SymbolConfiguration(pointSize: 300, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(white: 0.97, alpha: 1)]))
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
          let img = base.withSymbolConfiguration(conf) else { return false }
    var rect = NSRect(x: 0, y: 0, width: img.size.width, height: img.size.height)
    guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }

    // Fit the glyph into a centred box (~58% of the canvas), preserving aspect.
    let box = d * 0.56
    let aspect = CGFloat(cg.width) / CGFloat(cg.height)
    let w = aspect >= 1 ? box : box * aspect
    let h = aspect >= 1 ? box / aspect : box
    let x = (d - w) / 2, yTop = (d - h) / 2

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: d * 0.06, color: accent.copy(alpha: 0.95)!)
    // The bitmap context is already bottom-left origin, where `ctx.draw` renders
    // a CGImage UPRIGHT. The previous extra y-flip here inverted every
    // asymmetric glyph (trophy/crown/hare/flame all came out upside down), so
    // draw without it. `yTop` is vertically centred, so position is unchanged.
    ctx.draw(cg, in: CGRect(x: x, y: yTop, width: w, height: h))
    ctx.restoreGState()
    return true
}

if symbolName.isEmpty || !drawSymbol(symbolName) {
    if !symbolName.isEmpty { FileHandle.standardError.write("⚠️  symbol '\(symbolName)' not found — using bolt\n".data(using: .utf8)!) }
    drawBolt()
}

guard let img = ctx.makeImage(),
      let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError() }
CGImageDestinationAddImage(dst, img, nil); CGImageDestinationFinalize(dst)
