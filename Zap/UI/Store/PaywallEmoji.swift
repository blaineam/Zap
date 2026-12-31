//
//  PaywallEmoji.swift
//
//  The emoji in the paywall's pictures. They are text laid over the picture, so every device shows its own set and none is stored
//  in a picture file.
//

import SwiftUI

/// Goes over a picture that fills its frame, and follows it: the same scale and the same trimmed edges as `SuiteFill`.
struct PaywallEmojiLayer: View {
    /// The picture's name in the asset catalog. One without emoji draws nothing.
    let picture: String
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let sheet = PaywallEmoji.sheets[picture] {
            let marks = sheet.marks
            // A picture that shows GIFs moves. It keeps still under Reduce Motion.
            let moves: Bool = picture.contains("-gif") && !still
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { time in
                let clock: Double = !moves ? 0 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
                Canvas { context, size in
                    let scale: CGFloat = max(size.width / sheet.size.width, size.height / sheet.size.height)
                    let left: CGFloat = (size.width - sheet.size.width * scale) / 2
                    let top: CGFloat = (size.height - sheet.size.height * scale) / 2
                    for (index, mark) in marks.enumerated() {
                        let font: CGFloat = mark.size * scale
                        let text = context.resolve(Text(verbatim: mark.emoji).font(.system(size: font)))
                        // Emoji sets differ in width, so each is brought to the width the picture was drawn for.
                        let width: CGFloat = text.measure(in: CGSize(width: 2000, height: 2000)).width
                        guard width > 0 else { continue }
                        var layer = context
                        layer.translateBy(x: left + mark.x * scale, y: top + mark.y * scale)
                        // Both waves end where they began, so the loop has no jump.
                        let phase: Double = 2 * Double.pi * clock + Double(index) * Double.pi / 2
                        let hop: CGFloat = CGFloat(moves ? abs(sin(phase)) : 0) * font * 0.13
                        let sway: Double = moves ? 9 * sin(phase) : 0
                        layer.translateBy(x: 0, y: -hop)
                        layer.rotate(by: .degrees(mark.angle + sway))
                        layer.scaleBy(x: font * 1.2 / width, y: font * 1.2 / width)
                        layer.draw(text, at: .zero, anchor: .center)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct PaywallEmojiMark: Sendable {
    let emoji: String, x: CGFloat, y: CGFloat, size: CGFloat, angle: Double
}

struct PaywallEmojiSheet: Sendable {
    /// The picture's size in points.
    let size: CGSize
    /// One mark after another, split by "|": emoji, x, y, size and angle, split by spaces.
    let list: String

    var marks: [PaywallEmojiMark] {
        list.split(separator: "|").compactMap { entry in
            let part = entry.split(separator: " ")
            guard part.count == 5, let x = Double(part[1]), let y = Double(part[2]), let size = Double(part[3]), let angle = Double(part[4]) else { return nil }
            return PaywallEmojiMark(emoji: String(part[0]), x: x, y: y, size: size, angle: angle)
        }
    }
}

enum PaywallEmoji {
    static let sheets: [String: PaywallEmojiSheet] = [
        "Paywall-hero": PaywallEmojiSheet(size: CGSize(width: 430, height: 520),
            list: "🏀 94.7 176.7 41.5 -14|🎮 335.3 182.4 41.5 13|📺 100.3 278.2 39.8 10|🐉 331.6 282 39.8 -11|⚽ 156.7 141 34.6 -5|📖 273.3 139.1 34.6 6"),
        "Paywall-hero-wide": PaywallEmojiSheet(size: CGSize(width: 900, height: 560),
            list: "🏀 277.2 150.7 59.6 -14|🎮 622.8 158.8 59.6 13|📺 285.3 296.5 57.1 10|🐉 617.4 301.9 57.1 -11|⚽ 366.3 99.4 49.7 -5|📖 533.7 96.7 49.7 6"),
        "Paywall-pop-culture": PaywallEmojiSheet(size: CGSize(width: 520, height: 200),
            list: "🌸 148.8 110 39.7 -7.5|💥 222.9 106 39.7 -2.5|🎭 297.1 106 39.7 2.5|📺 371.2 110 39.7 7.5"),
        "Paywall-pop-culture-wide": PaywallEmojiSheet(size: CGSize(width: 1400, height: 200),
            list: "🌸 540 110 57 -7.5|💥 646.7 106 57 -2.5|🎭 753.3 106 57 2.5|📺 860 110 57 7.5"),
        "Paywall-pack-teamsports": PaywallEmojiSheet(size: CGSize(width: 230, height: 180),
            list: "⚽ 34.8 99.6 28.6 -7.5|🏈 88.3 95.6 28.6 -2.5|⚾ 141.7 95.6 28.6 2.5|🏀 195.2 99.6 28.6 7.5"),
        "Paywall-pack-sportswheels": PaywallEmojiSheet(size: CGSize(width: 230, height: 180),
            list: "🏒 34.8 99.6 28.6 -7.5|🏅 88.3 95.6 28.6 -2.5|🏎️ 141.7 95.6 28.6 2.5|🏆 195.2 99.6 28.6 7.5"),
        "Paywall-pack-gamestech": PaywallEmojiSheet(size: CGSize(width: 230, height: 180),
            list: "🎮 46.8 97.6 36.5 -5|🎲 115 93.6 36.5 0|💻 183.2 97.6 36.5 5"),
        "Paywall-pack-legends": PaywallEmojiSheet(size: CGSize(width: 230, height: 180),
            list: "📖 46.8 97.6 36.5 -5|🐉 115 93.6 36.5 0|⭐ 183.2 97.6 36.5 5"),
    ]
}
