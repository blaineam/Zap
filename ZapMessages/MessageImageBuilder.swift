import UIKit
import ZapCore

#if ZAP_TESTS_HOST
@testable import Zap
#endif

/// Renders the image that rides in the Zap iMessage bubble — an electric
/// scoreboard card so the thread shows the live match state at a glance.
/// The top-left corner is kept clear because Messages overlays the app badge
/// there. Decorative lightning is faint + in the margins so the scores and
/// status stay perfectly legible.
enum MessageImageBuilder {
    static func image(for match: Match) -> UIImage {
        let size = CGSize(width: 600, height: 360)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // --- background: storm gradient + electric glows ---
            let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [rgb(0.043, 0.063, 0.149), rgb(0.102, 0.075, 0.251), rgb(0.165, 0.102, 0.353)] as CFArray,
                locations: [0, 0.55, 1])!
            cg.drawLinearGradient(bg, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            glow(cg, CGPoint(x: 300, y: 200), 230, rgb(1, 0.85, 0.1, 0.18))
            glow(cg, CGPoint(x: 70, y: 320), 200, rgb(0.12, 0.6, 1, 0.16))
            glow(cg, CGPoint(x: 540, y: 60), 190, rgb(0.62, 0.32, 1, 0.16))

            // --- faint decorative lightning in the margins (kept off the text) ---
            decorBolt(cg, from: CGPoint(x: 560, y: -10), to: CGPoint(x: 500, y: 150), color: rgb(0.7, 0.85, 1, 0.18))
            decorBolt(cg, from: CGPoint(x: 40, y: 370), to: CGPoint(x: 95, y: 235), color: rgb(1, 0.85, 0.2, 0.16))

            let p1 = match.player(at: .one), p2 = match.player(at: .two)
            let s1 = match.score(for: .one), s2 = match.score(for: .two)
            let c1 = color(p1.colorHex), c2 = color(p2.colorHex)

            // --- wordmark, centered up top (clear of the top-left badge) ---
            text("ZAP TRIVIA", center: 300, y: 24, size: 24, weight: .black,
                 color: uirgb(1, 0.83, 0), tracking: 4)

            // --- center bolt (the vs divider, the focal point) ---
            drawHeroBolt(cg, centerX: 300, centerY: 205, height: 150)

            // --- player 1 (left) ---
            dot(cg, CGPoint(x: 62, y: 150), 9, c1)
            text(p1.shownName, left: 80, y: 142, size: 22, weight: .heavy, color: c1, maxWidth: 180)
            text("\(s1)", left: 60, y: 172, size: 56, weight: .black, color: c1)

            // --- player 2 (right) ---
            dot(cg, CGPoint(x: 538, y: 150), 9, c2)
            text(p2.shownName, right: 522, y: 142, size: 22, weight: .heavy, color: c2, maxWidth: 180)
            text("\(s2)", right: 540, y: 172, size: 56, weight: .black, color: c2)

            // --- status pill (centered, opaque so text reads over anything) ---
            let status: String
            let statusColor: UIColor
            if match.isComplete {
                let winner = match.outcome == .player1Won ? p1.shownName
                    : match.outcome == .player2Won ? p2.shownName : nil
                status = winner.map { "👑  " + String(localized: "\($0) Wins!").uppercased() }
                    ?? "🤝  " + String(localized: "It's a Tie!").uppercased()
                statusColor = uirgb(1, 0.83, 0)
            } else {
                let round = min(match.totalAnswers / 2 + 1, match.totalRounds)
                status = String(localized: "Round \(round) of \(match.totalRounds)").uppercased()
                statusColor = uirgb(0.96, 0.97, 1)
            }
            pill(cg, centerX: 300, centerY: 322, text: status, textColor: statusColor)
        }
    }

    // MARK: - Pieces

    private static func drawHeroBolt(_ cg: CGContext, centerX: CGFloat, centerY: CGFloat, height: CGFloat) {
        let path = boltPath(centerX: centerX, centerY: centerY, height: height)
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 22, color: rgb(1, 0.83, 0.1, 0.9))
        cg.addPath(path); cg.setFillColor(rgb(1, 0.86, 0.2)); cg.fillPath()
        cg.restoreGState()
        cg.saveGState(); cg.addPath(path); cg.clip()
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [rgb(1, 0.94, 0.42), rgb(1, 0.82, 0.1), rgb(1, 0.62, 0.03)] as CFArray, locations: [0, 0.55, 1])!
        cg.drawLinearGradient(g, start: CGPoint(x: centerX, y: centerY - height/2),
                              end: CGPoint(x: centerX, y: centerY + height/2), options: [])
        cg.restoreGState()
        cg.addPath(path); cg.setStrokeColor(rgb(0.35, 0.16, 0, 0.85)); cg.setLineWidth(3); cg.setLineJoin(.round); cg.strokePath()
    }

    private static func boltPath(centerX cx: CGFloat, centerY cy: CGFloat, height h: CGFloat) -> CGPath {
        let w = h * 0.62
        // Z-bolt, local space (y down). Origin = centre.
        let pts: [CGPoint] = [
            CGPoint(x: 0.16, y: -0.50), CGPoint(x: -0.26, y: 0.04), CGPoint(x: -0.05, y: 0.04),
            CGPoint(x: -0.16, y: 0.50), CGPoint(x: 0.26, y: -0.04), CGPoint(x: 0.05, y: -0.04),
        ].map { CGPoint(x: cx + $0.x * w, y: cy + $0.y * h) }
        let path = CGMutablePath()
        path.move(to: pts[0]); for p in pts.dropFirst() { path.addLine(to: p) }; path.closeSubpath()
        return path
    }

    private static func decorBolt(_ cg: CGContext, from a: CGPoint, to b: CGPoint, color: CGColor) {
        let path = CGMutablePath(); path.move(to: a)
        let steps = 6
        var seed: UInt64 = 0x9E37
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1; return CGFloat((seed >> 33) % 1000) / 1000 - 0.5 }
        for i in 1..<steps {
            let f = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * f + rnd() * 36, y: a.y + (b.y - a.y) * f + rnd() * 22)
            path.addLine(to: p)
        }
        path.addLine(to: b)
        cg.saveGState(); cg.setBlendMode(.plusLighter)
        cg.addPath(path); cg.setStrokeColor(color); cg.setLineWidth(3); cg.setLineCap(.round); cg.strokePath()
        cg.restoreGState()
    }

    private static func pill(_ cg: CGContext, centerX: CGFloat, centerY: CGFloat, text s: String, textColor: UIColor) {
        let font = UIFont.systemFont(ofSize: 22, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor,
                                                     .kern: 1.5]
        let sz = (s as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 22, h: CGFloat = sz.height + 16
        let w = sz.width + pad * 2
        let rect = CGRect(x: centerX - w/2, y: centerY - h/2, width: w, height: h)
        cg.addPath(CGPath(roundedRect: rect, cornerWidth: h/2, cornerHeight: h/2, transform: nil))
        cg.setFillColor(rgb(0, 0, 0, 0.32)); cg.fillPath()
        cg.addPath(CGPath(roundedRect: rect, cornerWidth: h/2, cornerHeight: h/2, transform: nil))
        cg.setStrokeColor(rgb(1, 1, 1, 0.12)); cg.setLineWidth(1); cg.strokePath()
        (s as NSString).draw(at: CGPoint(x: centerX - sz.width/2, y: centerY - sz.height/2), withAttributes: attrs)
    }

    private static func dot(_ cg: CGContext, _ c: CGPoint, _ r: CGFloat, _ color: UIColor) {
        cg.saveGState(); cg.setShadow(offset: .zero, blur: 8, color: color.withAlphaComponent(0.8).cgColor)
        cg.setFillColor(color.cgColor); cg.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi*2, clockwise: false); cg.fillPath()
        cg.restoreGState()
    }

    private static func glow(_ cg: CGContext, _ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color, color.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        cg.saveGState(); cg.setBlendMode(.plusLighter)
        cg.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        cg.restoreGState()
    }

    // MARK: - Text helpers (alignment + optional tracking / truncation)

    private static func text(_ s: String, left x: CGFloat, y: CGFloat, size: CGFloat, weight: UIFont.Weight, color: UIColor, maxWidth: CGFloat? = nil) {
        draw(s, x: x, y: y, size: size, weight: weight, color: color, align: .left, maxWidth: maxWidth)
    }
    private static func text(_ s: String, right x: CGFloat, y: CGFloat, size: CGFloat, weight: UIFont.Weight, color: UIColor, maxWidth: CGFloat? = nil) {
        draw(s, x: x, y: y, size: size, weight: weight, color: color, align: .right, maxWidth: maxWidth)
    }
    private static func text(_ s: String, center x: CGFloat, y: CGFloat, size: CGFloat, weight: UIFont.Weight, color: UIColor, tracking: CGFloat = 0) {
        draw(s, x: x, y: y, size: size, weight: weight, color: color, align: .center, tracking: tracking)
    }

    private enum Align { case left, right, center }
    private static func draw(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: UIFont.Weight,
                             color: UIColor, align: Align, tracking: CGFloat = 0, maxWidth: CGFloat? = nil) {
        var str = s
        var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight),
                                                     .foregroundColor: color]
        if tracking != 0 { attrs[.kern] = tracking }
        var sz = (str as NSString).size(withAttributes: attrs)
        if let maxWidth, sz.width > maxWidth {
            while sz.width > maxWidth, str.count > 1 {
                str = String(str.dropLast())
                sz = ("\(str)…" as NSString).size(withAttributes: attrs)
            }
            str += "…"
        }
        let drawX: CGFloat
        switch align {
        case .left: drawX = x
        case .right: drawX = x - sz.width
        case .center: drawX = x - sz.width / 2
        }
        (str as NSString).draw(at: CGPoint(x: drawX, y: y), withAttributes: attrs)
    }

    // MARK: - Colors
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
    private static func uirgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }
    private static func color(_ hex: String) -> UIColor {
        var v: UInt64 = 0; Scanner(string: hex).scanHexInt64(&v)
        return UIColor(red: CGFloat((v >> 16) & 0xFF)/255, green: CGFloat((v >> 8) & 0xFF)/255,
                       blue: CGFloat(v & 0xFF)/255, alpha: 1)
    }
}

private extension UIColor { } // (kept for clarity; helpers above return CGColor)
