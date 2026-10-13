import SwiftUI
import SpriteKit
import ZapCore

/// A deterministic, non-interactive presentation of the press-your-luck card
/// phase — used only as an App Store screenshot scene (`-zapScene draw`). Shows
/// the grid mid-draw: a few cards flipped, points banked into the round pot.
struct CardDrawShowcase: View {
    @EnvironmentObject private var model: AppModel
    private let ambiance = MenuAmbianceScene(size: CGSize(width: 400, height: 860))

    var body: some View {
        let cat = model.bank.category("science") ?? model.bank.categories.first
        let accent = cat.map { Color(hex: $0.accentHex) } ?? ZapTheme.voltYellow
        let grid = CardGrid(seed: 0xCAFE)
        let reveal = Array((0..<CardGrid.size).filter { !grid.card(at: $0).isZap }.prefix(3))

        return ZStack {
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea().allowsHitTesting(false)
            GeometryReader { geo in
                if PlayLayout.isWide(geo.size) {
                    VStack(spacing: 10) {
                        header
                        CardDrawView(grid: grid, accent: accent, onComplete: { _, _, _ in },
                                     wide: true, sidebar: AnyView(scoreboard(accent: accent)), preview: reveal)
                            .frame(maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                } else {
                    VStack(spacing: 18) {
                        header
                        scoreboard(accent: accent)
                        Spacer(minLength: 0)
                        CardDrawView(grid: grid, accent: accent, onComplete: { _, _, _ in }, preview: reveal)
                            .allowsHitTesting(false)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "xmark").font(.headline.weight(.bold)).foregroundStyle(ZapTheme.inkDim).padding(8)
            Spacer()
            Text("Round 3 / 7").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(ZapTheme.ink)
                .accessibilityIdentifier("showcase.round")
            Spacer()
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
                Circle().trim(from: 0, to: 0.7)
                    .stroke(ZapTheme.voltYellow, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("9").font(.system(size: 14, weight: .heavy, design: .rounded)).foregroundStyle(ZapTheme.ink)
            }.frame(width: 38, height: 38)
        }
    }

    private func scoreboard(accent: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill").foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 0) {
                Text("You").font(.caption.weight(.bold)).foregroundStyle(ZapTheme.ink)
                Text("14").font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(accent)
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.8), lineWidth: 2))
        )
    }
}
