import SwiftUI
import ZapCore

/// Shared card artwork used by both the interactive draw (`CardDrawView`) and the
/// spectator replay (`CardSpectatorView`), so the look stays identical whether
/// you're drawing or watching your opponent draw.

func cardValueColor(_ v: Int) -> Color {
    switch v {
    case 1: return ZapTheme.voltBlue
    case 2: return ZapTheme.voltYellow
    default: return Color(hex: "FF9F0A")
    }
}

/// The face-down back of a card (bolt watermark + accent border).
struct CardBackFace: View {
    let accent: Color
    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "1B2240"), Color(hex: "10142B")],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "bolt.fill")
                    .font(.system(size: 30, weight: .black))
                    .foregroundStyle(accent.opacity(0.30))
            )
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(accent.opacity(0.55), lineWidth: 1.5))
    }
}

/// The revealed face of a card — a Zap or a point value.
struct CardPipFace: View {
    let card: Card
    @ViewBuilder var body: some View {
        if card.isZap {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [ZapTheme.wrong.opacity(0.9), Color(hex: "7A0E12")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    VStack(spacing: 2) {
                        Image(systemName: "bolt.trianglebadge.exclamationmark.fill")
                            .font(.system(size: 26, weight: .black)).foregroundStyle(.white)
                        Text("ZAP!").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white)
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.4), lineWidth: 1.5))
        } else {
            let c = cardValueColor(card.value)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [c.opacity(0.32), c.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                .overlay(
                    VStack(spacing: 0) {
                        Text("\(card.value)").font(.system(size: 38, weight: .black, design: .rounded)).foregroundStyle(c)
                        Text(card.value == 1 ? "point" : "points").font(.system(size: 10, weight: .bold)).foregroundStyle(ZapTheme.inkDim)
                    }
                )
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(c.opacity(0.7), lineWidth: 1.5))
        }
    }
}

/// A quick horizontal shake for the Zap bust (shared by draw + spectator views).
struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(animatableData * .pi * 8) * 9, y: 0))
    }
}

/// A single card that flips between back and face based on `isUp` (3D Y-flip).
struct FlipCard: View {
    let card: Card
    let accent: Color
    let isUp: Bool
    var body: some View {
        ZStack {
            CardBackFace(accent: accent).opacity(isUp ? 0 : 1)
            CardPipFace(card: card).opacity(isUp ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)) // pre-flip so it reads upright
        }
        .rotation3DEffect(.degrees(isUp ? 180 : 0), axis: (x: 0, y: 1, z: 0))
    }
}
