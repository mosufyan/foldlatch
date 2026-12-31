import StoreKit
import SwiftUI

/// Shows a feature, or what Plus is when this person needs it for that feature.
struct InPlus<Content: View>: View {
    let perk: Perk
    /// True where nothing around it has a title bar.
    var alone = false
    @ViewBuilder var content: Content
    /// Someone who had it when they opened the screen isn't thrown out halfway.
    @State private var had = false
    var body: some View { if had || Plus.shared.has(perk) { content.onAppear { had = true } } else if alone { NavigationStack { PlusView(perk: perk) } } else { PlusView(perk: perk) } }
}

struct PlusView: View {
    var perk: Perk?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var presented
    @State private var plus = Plus.shared
    @State private var chosen: Product?
    @State private var busy = false
    @State private var asked = false
    @State private var managing = false
    @State private var trials: Set<String> = []
    @State private var failure: Failure?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                FoldMark(size: 90).frame(maxWidth: .infinity)
                Text(plus.active ? "You have Plus. Thank you." : perk.map { "\($0.title) \($0.many ? "are" : "is") part of Plus" } ?? "More room for what matters").font(.display(.largeTitle))
                SheetCard { VStack(alignment: .leading, spacing: 12) { ForEach(plus.active ? Perk.allCases : plus.missing, id: \.self) { Label($0.title, systemImage: $0.icon) } } }
                Text("Free keeps up to \(plus.plan.freeItems) items. Every security feature is free, and so is viewing, exporting and deleting what you have.").font(.subheadline).foregroundStyle(Color.inkSoft)
                if !plus.active { offers }
                if plus.active { Button("Manage subscription") { managing = true }.font(.subheadline).frame(minHeight: 44) }
                HStack { Button("Restore purchases") { Task { do { try await AppStore.sync(); await plus.refresh() } catch { failure = .init(error) } } }; Spacer(); Link("Terms", destination: Links.terms); Link("Privacy", destination: Links.privacy) }.font(.subheadline).frame(minHeight: 44)
            }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Foldlatch Plus").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden(presented && perk != nil).toolbar { ToolbarItem(placement: .cancellationAction) { if presented, perk != nil { Button("Not now", role: .cancel) { dismiss() } } } }
        .task { await load() }.failureAlert($failure).manageSubscriptionsSheet(isPresented: $managing)
    }
    @ViewBuilder private var offers: some View {
        if plus.products.isEmpty { if asked { VStack(alignment: .leading, spacing: 8) { Text("The App Store didn’t answer."); Button("Try again") { Task { await load() } } } } else { ProgressView().frame(maxWidth: .infinity) } }
        ForEach(plus.products) { p in
            Button { chosen = p; Haptic.select() } label: {
                HStack { VStack(alignment: .leading) { Text(p.displayName).font(.headline); Text(detail(p)).font(.subheadline).foregroundStyle(Color.inkSoft) }; Spacer(); Text(p.displayPrice).font(.title3.weight(.semibold)); Image(systemName: chosen == p ? "largecircle.fill.circle" : "circle").foregroundStyle(Color.coral) }
                    .padding().background(Color.sheet, in: .rect(cornerRadius: 16))
            }.buttonStyle(.plain).accessibilityAddTraits(chosen == p ? .isSelected : [])
        }
        if !plus.products.isEmpty {
            Button(busy ? "One moment…" : "Continue") { guard let chosen else { return }; busy = true; Task { defer { busy = false }; do { try await plus.buy(chosen); if plus.active { Haptic.unfold() } } catch { failure = .init(error) } } }.buttonStyle(PrimaryButton()).disabled(chosen == nil || busy)
            Text(terms).font(.footnote).foregroundStyle(Color.inkSoft)
        }
    }
    private func load() async {
        await plus.load(); asked = true; chosen = plus.products.first { $0.id.hasSuffix("yearly") } ?? plus.products.first; var t: Set<String> = []
        for p in plus.products { if let s = p.subscription, s.introductoryOffer?.paymentMode == .freeTrial, await s.isEligibleForIntroOffer { t.insert(p.id) } }; trials = t
    }
    private var terms: String {
        guard let c = chosen, let s = c.subscription else { return "You pay once. Nothing renews." }
        let each = s.subscriptionPeriod.unit == .year ? "a year" : "a month", trial = trials.contains(c.id) ? "Free for \(s.introductoryOffer.map { length($0.period) } ?? ""), then " : ""
        return "\(trial)\(c.displayPrice) \(each). It renews until you cancel, at least a day before the period ends, in your App Store account settings."
    }
    private func detail(_ p: Product) -> String { guard let s = p.subscription else { return "Pay once" }; let t = trials.contains(p.id) ? s.introductoryOffer.map { ", first \(length($0.period)) free" } ?? "" : ""; return (s.subscriptionPeriod.unit == .year ? "Per year" : "Per month") + t }
    private func length(_ p: Product.SubscriptionPeriod) -> String { let n = p.value; switch p.unit { case .day: return "\(n) days"; case .week: return n == 1 ? "week" : "\(n) weeks"; case .month: return n == 1 ? "month" : "\(n) months"; case .year: return n == 1 ? "year" : "\(n) years"; @unknown default: return "" } }
}
extension Perk { var many: Bool { switch self { case .items, .collage, .clip, .pdf, .smaller: true; default: false } } }
/// The website. Change here when Foldlatch has a domain of its own.
enum Links { static let site = URL(string: "https://vault.mohammedsufyan.com")!, privacy = site.appending(path: "privacy"), terms = site.appending(path: "terms"), support = site.appending(path: "support") }
