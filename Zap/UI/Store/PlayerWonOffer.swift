//
//  PlayerWonOffer.swift
//  Zap
//
//  The Player Won pitch inside the pack sheet: what it gets you, a Yearly /
//  Monthly choice with the real saving and the real free trial (both read from
//  the store products, never hard-coded), one clear button. Still optional and
//  honest: subscription only, cancel any time, the free game stays free.
//

import SwiftUI
import StoreKit
import MillerSuite
import ZapCore

struct PlayerWonOffer: View {
    let playerWon: PlayerWon
    @State private var tier: SuiteTier = .playerWon
    @State private var period: SuitePeriod = .yearly

    private var tiers: [SuiteTier] { PlayerWon.sellableTiers }

    private func product(_ tier: SuiteTier, _ period: SuitePeriod) -> Product? {
        playerWon.products(for: tier).first { SuiteProductID.parse($0.id)?.period == period }
    }

    private var selected: Product? { product(tier, period) }

    /// "Save 30%" for the yearly plan against twelve months, or nil.
    private func saving(_ tier: SuiteTier) -> String? {
        guard let m = product(tier, .monthly), let y = product(tier, .yearly), m.price > 0 else { return nil }
        let ratio = NSDecimalNumber(decimal: y.price / (m.price * 12)).doubleValue
        let pct = Int(((1 - ratio) * 100).rounded())
        return pct >= 5 ? String(localized: "Save \(pct)%") : nil
    }

    private func trialDays(_ p: Product) -> Int? {
        guard let offer = p.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let n = offer.period.value
        switch offer.period.unit {
        case .day: return n
        case .week: return n * 7
        case .month: return n * 30
        case .year: return n * 365
        @unknown default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            VStack(alignment: .leading, spacing: 10) {
                benefit("square.grid.2x2.fill", "Every pack in Zap, unlocked")
                benefit("gamecontroller.fill", "Every other Player Won game too")
                benefit("hand.thumbsup.fill", "Cancel any time. The free game stays free.")
            }
            if !playerWon.products.isEmpty {
                // Every plan is on screen at once: Player Won and Ultimate, each yearly and monthly.
                ForEach(tiers, id: \.self) { tierCard($0) }
                subscribeButton
                if let p = selected { billingNote(p) }
                lifetimeCard
            } else {
                unavailable
            }
            Text(String(localized: String.LocalizationValue(SuiteCopy.subscriptionOnly)))
                .font(.footnote).foregroundStyle(ZapTheme.inkDim)
            redeemButton
            HStack(spacing: 16) {
                Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    .accessibilityIdentifier("packs.terms")
                Link("Privacy Policy", destination: URL(string: "https://wemiller.com/privacy/")!)
                    .accessibilityIdentifier("packs.privacy")
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [ZapTheme.voltPurple.opacity(0.32), ZapTheme.voltBlue.opacity(0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [ZapTheme.voltBlue.opacity(0.9), ZapTheme.voltPurple.opacity(0.6)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1.5)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("packs.playerWon")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "crown.fill")
                .font(.title).foregroundStyle(ZapTheme.voltPurple)
                .frame(width: 52, height: 52)
                .background(Circle().fill(ZapTheme.voltPurple.opacity(0.22)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Player Won")
                    .font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(ZapTheme.ink)
                Text("Every pack. Every Player Won game.")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.voltBlue)
            }
        }
    }

    private func benefit(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(ZapTheme.voltBlue).frame(width: 24)
                .accessibilityHidden(true)
            Text(text).font(.subheadline).foregroundStyle(ZapTheme.ink)
        }
    }

    private func tierCard(_ t: SuiteTier) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: t == .ultimate ? "Ultimate" : "Player Won").font(.headline.weight(.heavy))
                    .foregroundStyle(ZapTheme.ink)
                Text(t == .ultimate ? "Games and utility apps" : "All games")
                    .font(.caption).foregroundStyle(ZapTheme.inkDim)
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { planChip(t, .yearly, title: "Yearly"); planChip(t, .monthly, title: "Monthly") }
                VStack(spacing: 10) { planChip(t, .yearly, title: "Yearly"); planChip(t, .monthly, title: "Monthly") }
            }
        }
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("packs.playerWon.tier.\(t.rawValue)")
    }

    /// No products came back (offline, store down, or not yet loaded): say so and let the player retry.
    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            if playerWon.isLoadingProducts {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading prices…").font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                }
            } else {
                Text("Prices are unavailable right now. Check your connection and try again.")
                    .font(.subheadline).foregroundStyle(ZapTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("packs.playerWon.unavailable")
                Button { Task { await playerWon.loadProducts() } } label: {
                    Text("Try Again").font(.headline.weight(.heavy)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Capsule().fill(LinearGradient(colors: [ZapTheme.voltBlue, ZapTheme.voltPurple], startPoint: .leading, endPoint: .trailing)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("packs.playerWon.retry")
            }
        }
        .padding(.top, 6)
    }

    private func planChip(_ t: SuiteTier, _ p: SuitePeriod, title: LocalizedStringKey) -> some View {
        let on = tier == t && period == p
        let prod = product(t, p)
        return Button { tier = t; period = p } label: {
            VStack(spacing: 3) {
                Text(title).font(.subheadline.weight(.bold))
                if let prod {
                    Text(verbatim: prod.displayPrice).font(.title3.weight(.heavy).monospacedDigit())
                }
                if p == .yearly, let prod {
                    Text("\((prod.price / 12).formatted(prod.priceFormatStyle)) a month")
                        .font(.caption).foregroundStyle(ZapTheme.inkDim)
                } else {
                    Text(verbatim: " ").font(.caption)
                }
            }
            .foregroundStyle(ZapTheme.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .overlay(alignment: .top) {
                if p == .yearly, let s = saving(t) {
                    Text(s).font(.caption2.weight(.heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(ZapTheme.voltPurple))
                        .offset(y: -10)
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(on ? ZapTheme.voltBlue.opacity(0.28) : Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(on ? ZapTheme.voltBlue : Color.white.opacity(0.12), lineWidth: on ? 2 : 1)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("packs.playerWon.plan.\(t.rawValue).\(p.rawValue)")
    }

    @ViewBuilder private var subscribeButton: some View {
        if let p = selected {
            Button {
                Task { await playerWon.buy(p) }
            } label: {
                VStack(spacing: 2) {
                    Text(buttonTitle(p)).font(.headline.weight(.heavy))
                    if trialDays(p) != nil {
                        Text("Then \(p.displayPrice) / \(period == .yearly ? String(localized: "year") : String(localized: "month"))")
                            .font(.caption)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Capsule().fill(LinearGradient(colors: [ZapTheme.voltBlue, ZapTheme.voltPurple], startPoint: .leading, endPoint: .trailing)))
            }
            .buttonStyle(.plain)
            .disabled(playerWon.isWorking)
            .accessibilityIdentifier("packs.playerWon.\(p.id)")
        }
    }

    /// App Review 3.1.2(c): trial length, what is billed after it, and automatic renewal, all from StoreKit.
    private func billingNote(_ p: Product) -> some View {
        let per = period == .yearly ? String(localized: "per year") : String(localized: "per month")
        let text = trialDays(p).map {
            String(localized: "\($0)-day free trial, then \(p.displayPrice) \(per). Renews automatically until you cancel in your Apple Account settings.")
        } ?? String(localized: "\(p.displayPrice) \(per). Renews automatically until you cancel in your Apple Account settings.")
        return Text(text)
            .font(.footnote).foregroundStyle(ZapTheme.inkDim)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("packs.playerWon.billingNote")
    }

    /// Ultimate Lifetime: one payment, no subscription. Shown only once the store returns the product.
    @ViewBuilder private var lifetimeCard: some View {
        if let p = playerWon.lifetimeProduct {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ultimate Lifetime").font(.headline.weight(.heavy)).foregroundStyle(ZapTheme.ink)
                Text("One payment. Every app and game, for good.")
                    .font(.subheadline).foregroundStyle(ZapTheme.voltBlue)
                Text(String(localized: String.LocalizationValue(SuiteCopy.lifetimeNote)))
                    .font(.footnote).foregroundStyle(ZapTheme.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
                Button { Task { await playerWon.buy(p) } } label: {
                    Text("Buy for \(p.displayPrice)").font(.headline.weight(.heavy)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Capsule().fill(LinearGradient(colors: [ZapTheme.voltPurple, ZapTheme.voltBlue], startPoint: .leading, endPoint: .trailing)))
                }
                .buttonStyle(.plain)
                .disabled(playerWon.isWorking)
                .accessibilityIdentifier("packs.playerWon.\(p.id)")
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("packs.playerWon.lifetime")
        }
    }

    /// Apple's own redeem sheet: how a gifted offer code is claimed. The purchase arrives through Transaction.updates.
    @ViewBuilder private var redeemButton: some View {
        if SuiteOfferCode.isSupported {
            Button { Task { await SuiteOfferCode.present() } } label: {
                Label("Redeem offer code", systemImage: "gift")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.voltBlue)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("packs.playerWon.redeem")
        }
    }

    private func buttonTitle(_ p: Product) -> String {
        if let days = trialDays(p) { return String(localized: "Try \(days) days free") }
        return String(localized: "Subscribe for \(p.displayPrice)")
    }
}
