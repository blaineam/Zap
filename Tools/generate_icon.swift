// Renders the Zap app icon (navy storm gradient + electric yellow bolt) at
// 1024×1024 and writes it to the path given as argv[1]. Run with `swift`.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let w = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 1024 : 1024
let h = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3]) ?? w : w
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("ctx")
}

// Background gradient.
let colors = [CGColor(red: 0.04, green: 0.06, blue: 0.15, alpha: 1),
              CGColor(red: 0.11, green: 0.07, blue: 0.27, alpha: 1)] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])

// Glow behind the bolt.
let glow = CGColor(red: 1, green: 0.83, blue: 0, alpha: 0.35)
ctx.setFillColor(glow)
ctx.addArc(center: CGPoint(x: w/2, y: h/2), radius: CGFloat(min(w, h)) * 0.34,
           startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.fillPath()

// Lightning bolt polygon (centered).
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    // Input in 0..1 design space; flip Y for CG.
    CGPoint(x: x * CGFloat(w), y: (1 - y) * CGFloat(h))
}
let bolt = [p(0.56,0.86), p(0.34,0.50), p(0.47,0.50), p(0.42,0.16),
            p(0.66,0.56), p(0.52,0.56)]
ctx.beginPath()
ctx.move(to: bolt[0])
for pt in bolt.dropFirst() { ctx.addLine(to: pt) }
ctx.closePath()
ctx.setFillColor(CGColor(red: 1, green: 0.83, blue: 0, alpha: 1))
ctx.fillPath()

guard let image = ctx.makeImage() else { fatalError("image") }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("dest")
}
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(outPath)")
