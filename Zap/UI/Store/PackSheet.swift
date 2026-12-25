//
//  PackSheet.swift
//  Zap
//
//  The one place Zap asks for money: what each optional pack adds, one price,
//  one free pick, Player Won, restore, and the honest note that it is all
//  optional. The free core never changes.
//

import SwiftUI
import StoreKit
import MillerSuite
import ZapCore

/// Which pack a locked tile wanted, so the sheet can scroll to it.
struct PackSheetRequest: Identifiable, Equatable {
    let slug: String?
    var id: String { slug ?? "all" }
}

extension View {
    func packSheet(_ request: Binding<PackSheetRequest?>) -> some View {
        sheet(item: request) { r in PackSheet(focus: r.slug) }
    }
}

struct PackSheet: View {
    var focus: String?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let store = PackStore.shared
    private let playerWon = PlayerWon.shared
    @State private var confirming: CategoryPack?
    @State private var glow = false
    @State private var gridWidth: CGFloat = 0

    var body: some View {
        page.onAppear { PlansOffer.center.plansOpened() }
    }

    private var page: some View {
        NavigationStack {
            ZStack {
                backdrop
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            hero
                            freePickBanner
                            packGrid
                            Text("One purchase per pack, yours on every device signed in to your Apple Account. No subscription.")
                                .font(.footnote).foregroundStyle(ZapTheme.inkDim)
                            playerWonSection
                                .frame(maxWidth: 640).frame(maxWidth: .infinity)
                            Button("Restore Purchases") { Task { await store.restore() } }
                                .frame(maxWidth: .infinity)
                                .disabled(store.isWorking)
                                .accessibilityIdentifier("packs.restore")
                            if let message = store.message ?? playerWon.message {
                                Text(message).font(.footnote).foregroundStyle(ZapTheme.inkDim)
                            }
                            Text(localizedSuite(SuiteCopy.supportNote))
                                .font(.footnote).foregroundStyle(ZapTheme.inkDim)
                                .accessibilityIdentifier("packs.supportNote")
                        }
                        .padding()
                        .frame(maxWidth: 980)
                        .frame(maxWidth: .infinity)
                    }
                    .onAppear {
                        if let focus { withAnimation { proxy.scrollTo(focus, anchor: .center) } }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("packs.done")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .modifier(PageSizing())
        .task { await store.refresh(); await playerWon.refresh() }
        .onAppear {
            if zapMotionAllowed(reduceMotion: reduceMotion) {
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { glow = true }
            }
        }
        .alert(confirming.map { String(localized: "Make \($0.title) your free pack?") } ?? "",
               isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            Button("Choose") {
                if let pack = confirming { store.claimFreePick(pack) }
                confirming = nil
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: {
            Text("You can only choose one free pack, and it can't be changed later.")
        }
    }

    // MARK: Pieces

    private var backdrop: some View {
        ZStack {
            ZapTheme.background
            RadialGradient(colors: [ZapTheme.voltBlue.opacity(glow ? 0.30 : 0.18), .clear],
                           center: .topLeading, startRadius: 10, endRadius: 520)
            RadialGradient(colors: [ZapTheme.voltPurple.opacity(glow ? 0.18 : 0.30), .clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 560)
        }
        .ignoresSafeArea()
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 30, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Circle().fill(LinearGradient(colors: [ZapTheme.voltBlue, ZapTheme.voltPurple],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: ZapTheme.voltBlue.opacity(glow ? 0.8 : 0.35), radius: glow ? 18 : 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Category Packs")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(ZapTheme.ink)
                    .accessibilityIdentifier("packs.title")
                    .accessibilityAddTraits(.isHeader)
                Text("Zap's core is free: \(PackCatalog.freeCategoryIDs.count) categories, every mode and every leaderboard. Packs are optional extras.")
                    .font(.subheadline).foregroundStyle(ZapTheme.inkDim)
            }
        }
    }

    @ViewBuilder private var packGrid: some View {
        let packs = store.catalog.packs
        Group {
            if gridWidth >= 700 {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) { ForEach(packs.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)) { packCard($0).id($0.slug) } }
                    VStack(spacing: 14) { ForEach(packs.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)) { packCard($0).id($0.slug) } }
                }
            } else {
                VStack(spacing: 14) { ForEach(packs) { packCard($0).id($0.slug) } }
            }
        }
        .frame(maxWidth: .infinity)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { gridWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in gridWidth = w }
        })
    }

    @ViewBuilder private var freePickBanner: some View {
        let text: Text = {
            if let slug = store.freePickSlug, let pack = store.catalog.pack(slug: slug) {
                return Text("Your free pack: \(pack.title)")
            }
            return Text("Choose one pack to unlock free. You can only choose once.")
        }()
        HStack(spacing: 10) {
            Image(systemName: "gift.fill").foregroundStyle(.white)
            text.font(.subheadline.weight(.bold)).foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Capsule().fill(LinearGradient(colors: [ZapTheme.voltPurple.opacity(0.85), ZapTheme.voltBlue.opacity(0.85)],
                                                  startPoint: .leading, endPoint: .trailing)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("packs.freePickBanner")
    }

    private func questionCount(_ pack: CategoryPack) -> Int {
        pack.categoryIDs.reduce(0) { $0 + model.bank.questions(in: $1).count }
    }

    /// Up to three short real questions, one from each of the pack's categories.
    private func samples(_ pack: CategoryPack) -> [Question] {
        pack.categoryIDs.compactMap { id in
            model.bank.questions(in: id).first { $0.prompt.count <= 90 && $0.answers.count <= 4 && $0.answers.allSatisfy { $0.count <= 28 } }
        }.prefix(3).map { $0 }
    }

    private func packCard(_ pack: CategoryPack) -> some View {
        let unlocked = store.isUnlocked(pack)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: pack.symbol)
                    .font(.title2.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(pack.gradient))
                    .shadow(color: pack.accent.opacity(0.5), radius: 8)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.title).font(.title3.weight(.heavy)).foregroundStyle(ZapTheme.ink)
                    Text("\(questionCount(pack)) questions · \(pack.categoryIDs.count) categories")
                        .font(.caption.weight(.semibold)).foregroundStyle(pack.accent)
                }
                Spacer(minLength: 0)
            }
            ChipFlow(spacing: 6) {
                ForEach(pack.categoryIDs, id: \.self) { id in
                    Text(verbatim: model.bank.category(id)?.title ?? id)
                        .font(.caption.weight(.semibold)).foregroundStyle(ZapTheme.ink)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(pack.accent.opacity(0.22)))
                }
            }
            PackTeaser(questions: samples(pack), accent: pack.accent)
            if unlocked {
                Label(unlockedNote(pack), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ZapTheme.correct)
                    .accessibilityIdentifier("packs.unlocked.\(pack.slug)")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { buyButton(pack); freeButton(pack) }
                    VStack(spacing: 10) { buyButton(pack); freeButton(pack) }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [pack.accent.opacity(0.20), Color.white.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(pack.accent.opacity(focus == pack.slug ? 0.95 : 0.4), lineWidth: focus == pack.slug ? 2.5 : 1.5)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("packs.card.\(pack.slug)")
    }

    private func buyButton(_ pack: CategoryPack) -> some View {
        Button {
            Task { await store.buy(pack) }
        } label: {
            Text(buyTitle(pack)).font(.headline.weight(.heavy)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(Capsule().fill(pack.gradient))
        }
        .buttonStyle(.plain)
        .disabled(store.isWorking || store.price(for: pack) == nil)
        .accessibilityIdentifier("packs.buy.\(pack.slug)")
    }

    @ViewBuilder private func freeButton(_ pack: CategoryPack) -> some View {
        if store.canClaimFreePick {
            Button { confirming = pack } label: {
                Text("Take it free").font(.subheadline.weight(.bold)).foregroundStyle(ZapTheme.ink)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Capsule().strokeBorder(pack.accent, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("packs.free.\(pack.slug)")
        }
    }

    private func unlockedNote(_ pack: CategoryPack) -> String {
        if store.isOwned(pack) { return String(localized: "Unlocked") }
        if store.freePickSlug == pack.slug { return String(localized: "Your free pick") }
        return String(localized: "Included with Player Won")
    }

    private func buyTitle(_ pack: CategoryPack) -> String {
        if let price = store.price(for: pack) { return String(localized: "Unlock for \(price)") }
        return String(localized: "Unlock")
    }

    @ViewBuilder private var playerWonSection: some View {
        if playerWon.isActive {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: "Player Won").font(.headline).foregroundStyle(ZapTheme.ink)
                Label("Player Won is active. Every pack is unlocked.", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.correct)
                    .accessibilityIdentifier("packs.playerWonActive")
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("packs.playerWon")
        } else {
            PlayerWonOffer(playerWon: playerWon)
        }
    }

    /// The suite's English copy is the catalog key, translated in Localizable.xcstrings.
    private func localizedSuite(_ english: String) -> String {
        String(localized: String.LocalizationValue(english))
    }
}

/// iPad / Mac: a roomy page-sized sheet instead of the narrow form sheet.
private struct PageSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}
