//
//  PackSheet.swift
//  Zap
//
//  The one place Zap asks for money: five category packs, the free pick, Player Won and Ultimate, on the shared showcase
//  paywall (the content is in PaywallContent.swift). Buying stays where it was: packs in `PackStore`, plans in the shared
//  `SuitePaywallModel`.
//

import SwiftUI
import MillerSuite

/// Which pack a locked tile wanted, so the screen opens on it.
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
    @State private var store = PackShowcaseStore.combined()
    @Environment(\.dismiss) private var dismiss
    private let packs = PackStore.shared

    var body: some View {
        SuiteShowcaseView(store: store, content: .zap(freePick: freePick), style: .zap, focus: focusID) { bought in
            // After a pack the screen stays, because the rest is still for sale. A plan opens every pack.
            if packs.catalog.pack(productID: bought) == nil { dismiss() }
        }
        .task { PlansOffer.center.plansOpened() }
    }

    private var focusID: String? {
        #if DEBUG
        // App Review screenshots: `-PaywallFocus <product id>`.
        if let id = UserDefaults.standard.string(forKey: "PaywallFocus") { return id }
        #endif
        return focus.flatMap { packs.catalog.pack(slug: $0)?.productID }
    }

    private var freePick: SuiteShowcaseContent.FreePick? {
        guard packs.canClaimFreePick, !packs.bundleActive else { return nil }
        let catalog = packs.catalog
        return .init(
            productIDs: Set(catalog.packs.filter { !packs.isUnlocked($0) }.map(\.productID)),
            note: String(localized: "One pack is free. Pick your favorite."),
            confirmation: String(localized: "You can keep one pack free, once. It can't be changed later."),
            button: { id in String(localized: "Keep \(catalog.pack(productID: id)?.title ?? "") free") },
            claim: { [packs] id in if let pack = catalog.pack(productID: id) { packs.claimFreePick(pack) } })
    }
}

/// `PackStore` as the showcase needs it.
@MainActor @Observable
final class PackShowcaseStore: SuiteShowcaseStore {
    private let packs: PackStore

    init(packs: PackStore? = nil) { self.packs = packs ?? .shared }

    static func combined() -> SuiteCombinedShowcaseStore {
        let model = SuitePaywallModel(bundleID: PlayerWon.bundleID, family: .game)
        model.onPurchased = { await PlayerWon.shared.refresh() }
        // Nothing is sold twice: Ultimate leaves no plan to sell, and Player Won is not offered to someone who has it.
        let plans = SuiteModelShowcaseStore(model: model) { _, tier in
            let won = PlayerWon.shared
            return won.ownsForGood || (won.isActive && (won.tier == .ultimate || tier == .playerWon))
        }
        return SuiteCombinedShowcaseStore(own: PackShowcaseStore(), bundles: plans)
    }

    var offers: [SuiteShowcaseOffer] {
        packs.catalog.packs.compactMap { pack in
            let owned = packs.isUnlocked(pack)
            // No price yet and not theirs: the App Store hasn't answered, so it isn't offered.
            guard let price = packs.price(for: pack) ?? (owned ? "" : nil) else { return nil }
            return SuiteShowcaseOffer(id: pack.productID, name: pack.title,
                                      detail: pack.categoryIDs.count == 3 ? String(localized: "3 categories") : String(localized: "4 categories"),
                                      displayPrice: price, price: 0, term: .once, owned: owned)
        }
    }
    var busy: Bool { packs.isWorking }
    var message: String? { packs.message }
    func load() async {
        await packs.refresh()
        await PlayerWon.shared.refresh()
    }
    func buy(_ id: String) async -> SuiteShowcaseOutcome {
        guard let pack = packs.catalog.pack(productID: id) else { return .failed }
        let before = packs.message
        await packs.buy(pack)
        if packs.isOwned(pack) { return .bought }
        return packs.message == before ? .cancelled : .failed
    }
    func restore() async { await packs.restore() }
}
