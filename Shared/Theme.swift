import SwiftUI
import UIKit

/// Zap's electric brand palette + reusable styles. Keeps the high-voltage
/// look consistent across every screen: deep storm-navy backgrounds, electric
/// yellow primary, electric blue secondary, and a hot-magenta "wrong" red.
enum ZapTheme {
    static let voltYellow = Color(hex: "FFD400")
    static let voltBlue   = Color(hex: "1FB6FF")
    static let voltPurple = Color(hex: "BF5AF2")
    static let correct    = Color(hex: "34C759")
    static let wrong      = Color(hex: "FF375F")
    static let stormTop    = Color(hex: "0B1026")
    static let stormBottom = Color(hex: "1A1340")
    static let ink         = Color(hex: "F4F6FF")
    static let inkDim      = Color(hex: "9AA3C7")

    /// The signature animated storm gradient used as the app background.
    static var background: LinearGradient {
        LinearGradient(
            colors: [stormTop, stormBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension Color {
    /// Hex initializer (RGB or RRGGBB, optional leading '#').
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b: Double
        if s.count == 3 {
            r = Double((v >> 8) & 0xF) / 15
            g = Double((v >> 4) & 0xF) / 15
            b = Double(v & 0xF) / 15
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

extension Color {
    /// Multiply this colour's brightness (1.0 = same, >1 lighter, <1 darker).
    func adjusted(brightness factor: CGFloat) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: s, brightness: min(1, max(0, b * factor)), opacity: a)
    }
}

/// A glowing, glossy, tappable Zap button used for primary menu actions —
/// vertical brand gradient, a top sheen, a hairline rim, and a soft tinted glow.
struct ZapButtonStyle: ButtonStyle {
    var tint: Color = ZapTheme.voltYellow
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 20, weight: .heavy, design: .rounded))
            .foregroundStyle(ZapTheme.stormTop)
            // Inset the content first, THEN fill width, so the icon/label/chevron
            // never hug the rounded edges.
            .padding(.horizontal, 22)
            .padding(.vertical, 17)
            .frame(maxWidth: .infinity)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: [tint.adjusted(brightness: 1.18), tint, tint.adjusted(brightness: 0.82)],
                            startPoint: .top, endPoint: .bottom))
                    // Glossy top sheen.
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.4), .white.opacity(0.0)],
                            startPoint: .top, endPoint: .center))
                        .blendMode(.plusLighter)
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.28), lineWidth: 1)
                }
                .shadow(color: tint.opacity(configuration.isPressed ? 0.35 : 0.6),
                        radius: configuration.isPressed ? 5 : 18, y: 4)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
