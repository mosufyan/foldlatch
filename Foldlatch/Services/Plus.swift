import CryptoKit
import Foundation
import Observation
import StoreKit

/// Everything Plus can ever hold. Security, viewing, exporting and deleting aren't here, so no plan can take them away.
/// The same list is in server/src/plan.js.
enum Perk: String, CaseIterable, Sendable {
    case items, autoBackup, spaceSaver, links, sharedVaults, collage, clip, pdf, video, smaller
    var title: String {
        switch self {
        case .items: "Unlimited photos, videos and papers"; case .autoBackup: "Automatic encrypted backup"; case .spaceSaver: "Space saver"; case .links: "Share by link"; case .sharedVaults: "Start a shared vault"
        case .collage: "Collages"; case .clip: "Clips and GIFs"; case .pdf: "PDF tools"; case .video: "Trim and shrink videos"; case .smaller: "Smaller copies"
        }
    }
    var icon: String {
        switch self {
        case .items: "infinity"; case .autoBackup: "arrow.triangle.2.circlepath"; case .spaceSaver: "externaldrive.badge.checkmark"; case .links: "link"; case .sharedVaults: "person.2"
        case .collage: "rectangle.3.group"; case .clip: "movieclapper"; case .pdf: "doc.richtext"; case .video: "film"; case .smaller: "arrow.down.right.and.arrow.up.left"
        }
    }
}

/// What the owner has published: which perks are free, which are in Plus, and from when.
struct Plan: Codable, Equatable, Sendable {
    struct Rule: Codable, Equatable, Sendable { var plan: String, from: String?, keep: Bool? }
    var v = 1, seq = 0, live = false, freeItems = 250
    var perks: [String: Rule] = [:]

    static let ids = ["com.foldlatch.plus.monthly", "com.foldlatch.plus.yearly", "com.foldlatch.plus.lifetime"]
    static func day(_ s: String?) -> Date? {
        guard let p = s?.split(separator: "-", omittingEmptySubsequences: false).compactMap({ Int($0) }), p.count == 3 else { return nil }
        var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; let d = DateComponents(calendar: c, year: p[0], month: p[1], day: p[2]); return d.isValidDate ? d.date : nil
    }
    /// Does someone who has had the app since `joined` need Plus for this? Anything unclear is free.
    func needsPlus(_ p: Perk, joined: Date, now: Date = .now) -> Bool {
        guard live, let r = perks[p.rawValue], r.plan == "plus", let from = Self.day(r.from), from <= now else { return false }
        return !(r.keep ?? true) || joined >= from
    }
    /// Reads a published plan, only if the owner's key signed it.
    static func open(_ d: Data, key: P256.Signing.PublicKey) -> Plan? {
        struct Sealed: Decodable { let plan: Data, sig: Data }
        guard d.count < 20_000, let s = try? JSONDecoder().decode(Sealed.self, from: d), let sig = try? P256.Signing.ECDSASignature(rawRepresentation: s.sig),
              key.isValidSignature(sig, for: Data("foldlatch/1/plan\n".utf8) + s.plan), let p = try? JSONDecoder().decode(Plan.self, from: s.plan), p.v == 1 else { return nil }
        return p
    }
}

/// Foldlatch Plus. Everything stays free until the owner puts Plus on sale in the owner's console (see docs/LAUNCH.md).
@MainActor @Observable final class Plus {
    static let shared = Plus()
    private(set) var products: [Product] = []
    private(set) var active = false
    private(set) var plan = Plan()
    /// When this person first had the app, so they keep what was free then.
    @ObservationIgnored private(set) var joined: Date
    @ObservationIgnored private let d: UserDefaults
    @ObservationIgnored private let key: P256.Signing.PublicKey?
    @ObservationIgnored private var updates: Task<Void, Never>?
    private static let address = URL(string: "https://owner.foldlatch.app/plan.json")!

    init(_ d: UserDefaults = .standard, key: P256.Signing.PublicKey? = (Bundle.main.object(forInfoDictionaryKey: "FoldlatchPlanKey") as? String).flatMap { Data(base64Encoded: $0) }.flatMap { try? .init(x963Representation: $0) }) {
        self.d = d; self.key = key
        let t = d.double(forKey: "joined"); joined = t > 0 ? Date(timeIntervalSince1970: t) : .now; if t <= 0 { d.set(joined.timeIntervalSince1970, forKey: "joined") }
        if let key, let s = d.data(forKey: "plan"), let p = Plan.open(s, key: key) { plan = p }
    }
    #if DEBUG
    func use(_ p: Plan, joined j: Date) { plan = p; joined = j }
    #endif

    func start() {
        guard key != nil, updates == nil else { return }
        updates = Task { [weak self] in
            await self?.refresh(); await self?.findJoined(); await self?.fetch()
            for await r in Transaction.updates { if case .verified(let t) = r { await t.finish() }; await self?.refresh() }
        }
    }
    /// The App Store remembers the first download, even after the app was deleted. Test stores answer with a made-up date, so only the real one counts.
    private func findJoined() async { if case .verified(let t)? = try? await AppTransaction.shared, t.environment == .production, t.originalPurchaseDate < joined { joined = t.originalPurchaseDate; d.set(joined.timeIntervalSince1970, forKey: "joined") } }

    /// Once a day at most. The request is the same from every phone and carries nothing about the person or their vault.
    func fetch() async {
        guard key != nil, abs(Date.now.timeIntervalSince1970 - d.double(forKey: "planRead")) > 20 * 3600 else { return }
        let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.urlCache = nil; c.httpAdditionalHeaders = ["User-Agent": "Foldlatch", "Accept-Language": "en"]; c.timeoutIntervalForRequest = 20
        let s = URLSession(configuration: c); defer { s.finishTasksAndInvalidate() }
        guard let (b, r) = try? await s.data(from: Self.address), (r as? HTTPURLResponse)?.statusCode == 200, accept(b) else { return }
        d.set(Date.now.timeIntervalSince1970, forKey: "planRead")
    }
    /// An older plan can't be played back over a newer one.
    @discardableResult func accept(_ b: Data) -> Bool {
        guard let key, let p = Plan.open(b, key: key), p.seq >= plan.seq else { return false }
        if p != plan { plan = p; d.set(b, forKey: "plan") }; return true
    }

    func load() async { products = ((try? await Product.products(for: Plan.ids)) ?? []).sorted { $0.price < $1.price } }
    func refresh() async {
        var on = false
        for await r in Transaction.currentEntitlements { if case .verified(let t) = r, Plan.ids.contains(t.productID), t.revocationDate == nil { on = true } }
        active = on
    }
    func buy(_ p: Product) async throws { if case .success(let r) = try await p.purchase(), case .verified(let t) = r { await t.finish(); await refresh() } }

    func has(_ p: Perk) -> Bool { active || !plan.needsPlus(p, joined: joined) }
    func canAdd(_ n: Int, to store: VaultStore) -> Bool { has(.items) || store.index.items.count + n <= plan.freeItems }
    /// What this person would gain by buying.
    var missing: [Perk] { Perk.allCases.filter { plan.needsPlus($0, joined: joined) } }
}
