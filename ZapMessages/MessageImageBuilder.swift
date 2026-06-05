import UIKit
import ZapCore

/// Renders the image that rides in the Zap iMessage bubble — a compact
/// scoreboard card so the thread shows the live match state at a glance.
enum MessageImageBuilder {
    static func image(for match: Match) -> UIImage {
        let size = CGSize(width: 600, height: 320)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Storm gradient background.
            let colors = [UIColor(red: 0.04, green: 0.06, blue: 0.15, alpha: 1).cgColor,
                          UIColor(red: 0.10, green: 0.07, blue: 0.25, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])

            let p1 = match.player(at: .one), p2 = match.player(at: .two)
            let s1 = match.score(for: .one), s2 = match.score(for: .two)

            drawText("⚡ ZAP", at: CGPoint(x: 30, y: 24), size: 30, weight: .black, color: .init(red: 1, green: 0.83, blue: 0, alpha: 1))
            let status = match.isComplete ? "FINAL" : "ROUND \(min(match.totalAnswers / 2 + 1, match.totalRounds))/\(match.totalRounds)"
            drawText(status, at: CGPoint(x: size.width - 180, y: 32), size: 18, weight: .bold, color: .lightGray)

            drawScore(name: p1.displayName, score: s1, color: UIColor(white: 1, alpha: 1),
                      accent: hexColor(p1.colorHex), y: 110)
            drawScore(name: p2.displayName, score: s2, color: UIColor(white: 1, alpha: 1),
                      accent: hexColor(p2.colorHex), y: 200)

            if match.isComplete {
                let winner = match.outcome == .player1Won ? p1.displayName
                    : match.outcome == .player2Won ? p2.displayName : "Tie"
                drawText("👑 \(winner)", at: CGPoint(x: 30, y: 268), size: 22, weight: .heavy, color: .init(red: 1, green: 0.83, blue: 0, alpha: 1))
            } else {
                drawText("Tap to take your turn", at: CGPoint(x: 30, y: 268), size: 18, weight: .semibold, color: .lightGray)
            }
        }
    }

    private static func drawScore(name: String, score: Int, color: UIColor, accent: UIColor, y: CGFloat) {
        drawText(name, at: CGPoint(x: 40, y: y), size: 26, weight: .bold, color: color)
        let scoreStr = "\(score)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 40, weight: .black), .foregroundColor: accent
        ]
        let strSize = scoreStr.size(withAttributes: attrs)
        scoreStr.draw(at: CGPoint(x: 560 - strSize.width, y: y - 8), withAttributes: attrs)
    }

    private static func drawText(_ s: String, at p: CGPoint, size: CGFloat, weight: UIFont.Weight, color: UIColor) {
        (s as NSString).draw(at: p, withAttributes: [
            .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
        ])
    }

    private static func hexColor(_ hex: String) -> UIColor {
        var v: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&v)
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
