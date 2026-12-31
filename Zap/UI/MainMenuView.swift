import Combine
import MillerSuite
import SwiftUI
import SpriteKit
import ZapCore

struct MainMenuView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    @State private var showSettings = false
    @State private var showPacks = false
    private let packs = PackStore.shared
    @State private var boltPulse = false
    @State private var shimmer = false
    @State private var appear = false
    @State private var flash = false
    @State private var tapBounce = false

    @StateObject private var effects = ZapEffectsController()
    private let ambiance = MenuAmbianceScene(size: CGSize(width: 400, height: 860))
    private let flashTimer = Timer.publish(every: 3.4, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            // Ambient electric particle field behind everything.
            SpriteView(scene: ambiance, options: [.allowsTransparency])
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Small resizable windows (iPadOS) can be shorter than the menu's
            // fixed content — fall back to scrolling instead of clipping.
            GeometryReader { geo in
                let wide = PlayLayout.isWide(geo.size)
                ViewThatFits(in: .vertical) {
                    menuStack(spaced: true, wide: wide)
                    ScrollView(showsIndicators: false) { menuStack(spaced: false, wide: wide) }
                }
            }

            // Lightning overlay for the tap-the-bolt easter egg (taps pass through).
            ZapEffectsView(controller: effects)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .overlay(alignment: .topTrailing) {
            Button { sound.tap(); showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title2)
                    .foregroundStyle(ZapTheme.inkDim).padding()
            }
            .accessibilityIdentifier("menu.settings")
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                SuitePlansButton(owned: packs.bundleActive || !packs.ownedSlugs.isEmpty, colors: [ZapTheme.voltBlue, ZapTheme.voltPurple]) {
                    sound.tap(); showPacks = true
                }
                .padding(.leading, 12)
                if model.gameCenter.isAuthenticated {
                    Button { sound.tap(); AchievementsManager.shared.showDashboard() } label: {
                        Image(systemName: "trophy.fill").font(.title2)
                            .foregroundStyle(ZapTheme.voltYellow).padding()
                    }
                    .accessibilityIdentifier("menu.trophy")
                }
            }
            .frame(minHeight: 56)
        }
        .sheet(isPresented: $showPacks) { PackSheet() }
        .suiteOffer(PlansOffer.center) { PackSheet() }
        .onDisappear { PlansOffer.center.startedSomething() }
        .onAppear {
            PlansOffer.center.calmMoment()
            boltPulse = true
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) { shimmer = true }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.15)) { appear = true }
        }
        .onReceive(flashTimer) { _ in
            withAnimation(.easeOut(duration: 0.12)) { flash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.easeIn(duration: 0.5)) { flash = false }
            }
        }
    }

    /// `spaced: true` centers with Spacers (normal full-size layout);
    /// `spaced: false` is the compact scrolling variant where Spacers would
    /// collapse anyway — fixed padding keeps it tidy.
    @ViewBuilder
    private func menuStack(spaced: Bool, wide: Bool) -> some View {
        if wide {
            // Wide canvas: logo on the left, the three buttons on the right.
            VStack(spacing: 12) {
                if spaced { Spacer(minLength: 0) }
                HStack(spacing: 24) {
                    logo.frame(maxWidth: .infinity)
                    VStack(spacing: 26) {
                        buttons
                        if !model.contentReady {
                            ProgressView().tint(ZapTheme.voltYellow)
                        }
                    }
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                }
                if spaced { Spacer(minLength: 0) }
                footer
            }
            .padding(.vertical, spaced ? 0 : 20)
        } else {
            stackedMenu(spaced: spaced)
        }
    }

    private func stackedMenu(spaced: Bool) -> some View {
        VStack(spacing: 26) {
            if spaced { Spacer(minLength: 24) }
            logo
            if spaced { Spacer(minLength: 4) }
            buttons
            if !model.contentReady {
                ProgressView().tint(ZapTheme.voltYellow)
            }
            if spaced { Spacer() }
            footer
        }
        .padding(.vertical, spaced ? 0 : 20)
    }

    // MARK: - Logo

    private var logo: some View {
        VStack(spacing: 6) {
            ZStack {
                // Pulsing radial glow halo.
                Circle()
                    .fill(RadialGradient(colors: [ZapTheme.voltYellow.opacity(0.45), .clear],
                                         center: .center, startRadius: 4, endRadius: 130))
                    .frame(width: 260, height: 260)
                    .scaleEffect(boltPulse ? 1.08 : 0.92)
                    .opacity(boltPulse ? 1 : 0.7)
                    .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: boltPulse)

                Image(systemName: "bolt.fill")
                    .font(.system(size: 88, weight: .black))
                    .foregroundStyle(
                        LinearGradient(colors: [Color(hex: "FFF06A"), ZapTheme.voltYellow, Color(hex: "FF9F0A")],
                                       startPoint: .top, endPoint: .bottom))
                    .shadow(color: ZapTheme.voltYellow.opacity(0.9), radius: flash ? 36 : (boltPulse ? 22 : 12))
                    .overlay(
                        Image(systemName: "bolt.fill").font(.system(size: 88, weight: .black))
                            .foregroundStyle(.white).opacity(flash ? 0.85 : 0)
                    )
                    .scaleEffect((boltPulse ? 1.05 : 1.0) * (flash ? 1.06 : 1.0) * (tapBounce ? 1.2 : 1.0))
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: boltPulse)
                    .animation(.spring(response: 0.22, dampingFraction: 0.45), value: tapBounce)
            }
            .frame(height: 180)
            .contentShape(Rectangle())
            .onTapGesture { fireBolt() }
            .uiTestElement("menu.logo")

            zapTitle
                .accessibilityIdentifier("menu.title")
            Text("ELECTRIC TRIVIA")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(ZapTheme.voltBlue).tracking(7)
        }
    }

    /// "ZAP" with a brand gradient fill and a sweeping shimmer highlight.
    private var zapTitle: some View {
        let base = Text("ZAP").font(.system(size: 68, weight: .black, design: .rounded)).tracking(8)
        return base
            .foregroundStyle(LinearGradient(colors: [.white, ZapTheme.ink, Color(hex: "C9D2FF")],
                                            startPoint: .top, endPoint: .bottom))
            .overlay(
                LinearGradient(colors: [.clear, .white.opacity(0.9), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 90)
                    .offset(x: shimmer ? 200 : -200)
                    .blendMode(.plusLighter)
                    .mask(base)
            )
            .shadow(color: ZapTheme.voltBlue.opacity(0.35), radius: 12)
    }

    // MARK: - Buttons

    private var buttons: some View {
        VStack(spacing: 14) {
            menuButton("Solo Play", icon: "bolt.fill", tint: ZapTheme.voltYellow, index: 0, id: "menu.solo") {
                model.route = .category(.solo)
            }
            menuButton("Pass N' Play", icon: "person.2.fill", tint: ZapTheme.voltBlue, index: 1, id: "menu.passAndPlay") {
                model.route = .category(.passAndPlay)
            }
            menuButton("Play Online", icon: "globe", tint: ZapTheme.voltPurple, index: 2, id: "menu.online") {
                model.route = .online
            }
            menuButton("Play with Friends", icon: "link", tint: ZapTheme.correct, index: 3, id: "menu.friends") {
                model.route = .friends
            }
        }
        .padding(.horizontal, 32)
        .disabled(!model.contentReady)
        .opacity(model.contentReady ? 1 : 0.5)
    }

    private func menuButton(_ title: LocalizedStringKey, icon: String, tint: Color, index: Int, id: String,
                            action: @escaping () -> Void) -> some View {
        Button {
            sound.tap(); sound.play(.click); action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 19, weight: .heavy))
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).opacity(0.45)
            }
        }
        .buttonStyle(ZapButtonStyle(tint: tint))
        .accessibilityIdentifier(id)
        .opacity(appear ? 1 : 0)
        .offset(y: appear ? 0 : 24)
        .animation(.spring(response: 0.55, dampingFraction: 0.75).delay(0.12 * Double(index)), value: appear)
    }

    private var footer: some View {
        VStack(spacing: 2) {
            Text("\(model.bank.categories.count) categories · \(totalQuestions) questions")
                .font(.caption2.weight(.medium)).foregroundStyle(ZapTheme.inkDim)
                .accessibilityIdentifier("menu.footer.counts")
            if model.gameCenter.isAuthenticated, let name = model.gameCenter.localPlayer?.displayName {
                Text("Game Center: \(name)")
                    .font(.caption2).foregroundStyle(ZapTheme.inkDim.opacity(0.7))
                    .accessibilityIdentifier("menu.footer.gcName")
            }
        }
        .padding(.bottom, 12)
    }

    private var totalQuestions: Int {
        model.bank.categories.reduce(0) { $0 + model.bank.questions(in: $1.id).count }
    }

    /// Easter egg: tap the logo bolt to shoot down lightning. Fires on every tap.
    private func fireBolt() {
        sound.play(.zap)
        sound.tap()
        effects.strikeLogo()
        tapBounce = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { tapBounce = false }
    }
}
