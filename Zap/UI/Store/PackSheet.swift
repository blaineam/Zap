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
    private let store = PackStore.shared
    private let playerWon = PlayerWon.shared
    @State private var confirming: CategoryPack?

    var body: some View {
        NavigationStack {
            ZStack {
                ZapTheme.background.ignoresSafeArea()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Category Packs")
                                .font(.system(size: 28, weight: .heavy, design: .rounded))
                                .foregroundStyle(ZapTheme.ink)
                                .accessibilityIdentifier("packs.title")
                            Text("Zap's core is free: \(PackCatalog.freeCategoryIDs.count) categories, every mode and every leaderboard. Packs are optional extras.")
                                .font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                            freePickBanner
                            ForEach(store.catalog.packs) { pack in
                                packCard(pack).id(pack.slug)
                            }
                            Text("One purchase per pack, yours on every device signed in to your Apple Account. No subscription.")
                                .font(.footnote).foregroundStyle(ZapTheme.inkDim)
                            playerWonSection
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
        .task { await store.refresh(); await playerWon.refresh() }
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

    @ViewBuilder private var freePickBanner: some View {
        if let slug = store.freePickSlug, let pack = store.catalog.pack(slug: slug) {
            Label("Your free pack: \(pack.title)", systemImage: "gift.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.voltYellow)
                .accessibilityIdentifier("packs.freePickBanner")
        } else {
            Label("Choose one pack to unlock free. You can only choose once.", systemImage: "gift")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.voltYellow)
                .accessibilityIdentifier("packs.freePickBanner")
        }
    }

    private func packCard(_ pack: CategoryPack) -> some View {
        let unlocked = store.isUnlocked(pack)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: pack.symbol).font(.title2).frame(width: 34).foregroundStyle(ZapTheme.voltBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.title).font(.headline).foregroundStyle(ZapTheme.ink)
                    Text(categoryNames(pack)).font(.caption).foregroundStyle(ZapTheme.inkDim)
                }
                Spacer(minLength: 0)
            }
            if unlocked {
                Label(unlockedNote(pack), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.correct)
                    .accessibilityIdentifier("packs.unlocked.\(pack.slug)")
            } else {
                HStack(spacing: 10) {
                    Button {
                        Task { await store.buy(pack) }
                    } label: {
                        Text(buyTitle(pack)).frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isWorking || store.price(for: pack) == nil)
                    .accessibilityIdentifier("packs.buy.\(pack.slug)")
                    if store.canClaimFreePick {
                        Button("Take it free") { confirming = pack }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("packs.free.\(pack.slug)")
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(focus == pack.slug ? 0.5 : 0.1), lineWidth: 1.5)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("packs.card.\(pack.slug)")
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

    private func categoryNames(_ pack: CategoryPack) -> String {
        pack.categoryIDs.map { model.bank.category($0)?.title ?? $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var playerWonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "Player Won").font(.headline).foregroundStyle(ZapTheme.ink)
            if playerWon.isActive {
                Label("Player Won is active. Every pack is unlocked.", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.correct)
                    .accessibilityIdentifier("packs.playerWonActive")
            } else {
                Text("Unlocks every pack in Zap and in the other Player Won games while you subscribe.")
                    .font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                ForEach(PlayerWon.sellableTiers, id: \.self) { tier in
                    ForEach(playerWon.products(for: tier), id: \.id) { product in
                        Button {
                            Task { await playerWon.buy(product) }
                        } label: {
                            Text(verbatim: "\(product.displayName) · \(product.displayPrice)")
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(playerWon.isWorking)
                        .accessibilityIdentifier("packs.playerWon.\(product.id)")
                    }
                }
                Text(localizedSuite(SuiteCopy.subscriptionOnly))
                    .font(.footnote).foregroundStyle(ZapTheme.inkDim)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("packs.playerWon")
    }

    /// The suite's English copy is the catalog key, translated in Localizable.xcstrings.
    private func localizedSuite(_ english: String) -> String {
        String(localized: String.LocalizationValue(english))
    }
}
