import SwiftUI

/// The world's land, from Natural Earth (public domain), carried inside the app.
/// The map is drawn on this phone from it: no map service ever learns where your photos were taken.
enum WorldLand {
    static let rings: [[CGPoint]] = {
        guard let u = Bundle.main.url(forResource: "land", withExtension: "json"), let d = try? Data(contentsOf: u),
              let raw = try? JSONDecoder().decode([[Int]].self, from: d) else { return [] }
        return raw.map { r in stride(from: 0, to: r.count - 1, by: 2).map { CGPoint(x: Double(r[$0]) / 10, y: Double(r[$0 + 1]) / 10) } }
    }()
}

private extension Color {
    static let sea = Color(light: 0xD9E4EC, dark: 0x0C1A33)
    static let land = Color(light: 0xFBF8F2, dark: 0x1E2140)
}

/// How a longitude and latitude land on screen: a flat world, `zoom` times as wide as the view, centred on `centre`.
private struct Frame {
    var size: CGSize, zoom: Double, centre: CGPoint
    var width: Double { size.width * zoom }
    func point(_ lon: Double, _ lat: Double) -> CGPoint {
        CGPoint(x: size.width / 2 + (lon - centre.x) / 360 * width, y: size.height / 2 - (lat - centre.y) / 180 * width / 2)
    }
}

/// Every photo with a place, on a map drawn on this phone.
struct PhotoMapView: View {
    @Environment(VaultStore.self) private var store
    @State private var zoom = 1.0
    @State private var centre = CGPoint(x: 10, y: 25)
    @State private var pinch = 1.0
    @State private var anchor = CGPoint.zero
    @State private var drag = CGSize.zero
    @State private var fitted = false
    @State private var open: Bunch?
    @State private var size = CGSize(width: 390, height: 700)
    /// The world always fills the screen top to bottom; sideways it wraps round.
    private var least: Double { max(1, 2 * size.height / max(1, size.width)) }

    struct Bunch: Identifiable { let id: String; let items: [VaultItem]; let at: CGPoint }
    private var placed: [VaultItem] { store.visible.filter { $0.place != nil }.sorted { $0.createdAt > $1.createdAt } }

    var body: some View {
        GeometryReader { g in
            let f = Frame(size: g.size, zoom: zoom * pinch, centre: towards(anchor, pinch, in: g.size, from: CGPoint(x: centre.x - drag.width / (g.size.width * zoom * pinch) * 360, y: centre.y + drag.height / (g.size.width * zoom * pinch / 2) * 180)))
            ZStack {
                Canvas { c, _ in
                    c.fill(Path(CGRect(origin: .zero, size: g.size)), with: .color(.sea))
                    var land = Path()
                    for shift in [-360.0, 0, 360] { for r in WorldLand.rings { guard let first = r.first else { continue }; land.move(to: f.point(first.x + shift, first.y)); for q in r.dropFirst() { land.addLine(to: f.point(q.x + shift, q.y)) }; land.closeSubpath() } }
                    c.fill(land, with: .color(.land)); c.stroke(land, with: .color(Color.ink.opacity(0.14)), lineWidth: 0.6)
                }
                ForEach(bunches(f)) { b in
                    Button { open = b } label: { bubble(b) }.buttonStyle(.plain).position(b.at)
                        .accessibilityLabel(String.inflect("^[\(b.items.count) photo](inflect: true), taken \(b.items[0].createdAt.formatted(date: .abbreviated, time: .omitted))")).accessibilityIdentifier("map-bunch")
                }
                if placed.isEmpty {
                    ContentUnavailableView("No places yet", systemImage: "map", description: Text("Photos taken with location turned on appear here. Foldlatch draws this map on your phone, so where they were taken is never sent anywhere."))
                        .padding(28).background(.regularMaterial, in: .rect(cornerRadius: 24)).padding(30)
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture().onChanged { drag = $0.translation }.onEnded { _ in centre = f.centre; drag = .zero; clamp() })
            .simultaneousGesture(MagnifyGesture().onChanged { v in anchor = v.startLocation; pinch = min(60 / zoom, max(least / zoom, v.magnification)) }.onEnded { _ in centre = towards(anchor, pinch, in: g.size, from: centre); zoom *= pinch; pinch = 1; clamp() })
            .onTapGesture(count: 2) { at in let m = min(2, 60 / zoom); withAnimation(.snappy) { centre = towards(at, m, in: g.size, from: centre); zoom *= m; clamp() } }
            .onAppear { size = g.size; if !fitted { fitted = true; fit(g.size) } }.onChange(of: g.size) { _, n in size = n; zoom = max(zoom, least); clamp() }
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Map").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Show all", systemImage: "scope") { withAnimation(.snappy) { fit(size) } } } }
        .sheet(item: $open) { b in
            NavigationStack {
                ScrollView { ItemGrid(items: b.items.reversed(), selecting: false, selection: .constant([])) }
                    .navigationTitle(String.inflect("^[\(b.items.count) photo](inflect: true)")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } } }
                    .paperBackground()
            }.presentationDetents([.medium, .large])
        }
    }

    /// Nearby photos join into one bubble, so the map stays readable at any zoom.
    private func bunches(_ f: Frame) -> [Bunch] {
        let cell = 58.0
        var groups: [String: [VaultItem]] = [:], order: [String] = []
        for i in placed {
            guard let p = i.place, let s = [-360.0, 0, 360].map({ f.point(p[1] + $0, p[0]) }).first(where: { $0.x > -cell && $0.x < f.size.width + cell }), s.y > -cell, s.y < f.size.height + cell else { continue }
            let key = "\(Int((s.x / cell).rounded(.down))),\(Int((s.y / cell).rounded(.down)))"
            if groups[key] == nil { order.append(key) }; groups[key, default: []].append(i)
        }
        return order.map { k in
            let g = groups[k]!; let pts = g.compactMap { $0.place }.compactMap { q in [-360.0, 0, 360].map({ f.point(q[1] + $0, q[0]) }).first(where: { $0.x > -cell && $0.x < f.size.width + cell }) }
            return Bunch(id: k + g[0].id.uuidString, items: g, at: CGPoint(x: pts.map(\.x).reduce(0, +) / Double(pts.count), y: pts.map(\.y).reduce(0, +) / Double(pts.count)))
        }
    }
    private func bubble(_ b: Bunch) -> some View {
        Thumb(item: b.items[0]).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
            .overlay(alignment: .topTrailing) {
                if b.items.count > 1 { Text(b.items.count.formatted()).font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22).background(Color.coralFill, in: .capsule).overlay { Capsule().strokeBorder(.white, lineWidth: 1.5) }.offset(x: 8, y: -8) }
            }
            .frame(minWidth: 60, minHeight: 60)
    }
    /// Zooming by `m` keeps the spot under the fingers where it is.
    private func towards(_ a: CGPoint, _ m: Double, in size: CGSize, from c: CGPoint) -> CGPoint {
        guard m != 1, size.width > 0 else { return c }; let w = size.width * zoom, k = 1 - 1 / m
        return CGPoint(x: c.x + (a.x - size.width / 2) / w * 360 * k, y: c.y - (a.y - size.height / 2) / (w / 2) * 180 * k)
    }
    /// Starts framed on where your photos are.
    private func fit(_ size: CGSize) {
        let ps = placed.compactMap(\.place); guard !ps.isEmpty, size.width > 0 else { return }
        let lats = ps.map { $0[0] }, lons = ps.map { $0[1] }
        // Centred on the middle photo, so most of them are on screen even when they span the world.
        centre = CGPoint(x: lons.sorted()[lons.count / 2], y: lats.sorted()[lats.count / 2])
        let spanLon = max(2, lons.max()! - lons.min()!) * 1.4, spanLat = max(2, lats.max()! - lats.min()!) * 1.4
        zoom = min(60, max(max(1, 2 * size.height / size.width), min(360 / spanLon, 180 / spanLat * 2 * size.height / size.width)))
        clamp()
    }
    /// Keeps the poles at the screen's edges, so there's never empty space above or below.
    private func clamp() { let half = size.height / (size.width * zoom / 2) * 90; let room = max(0, 90 - half); centre.y = min(room, max(-room, centre.y)); while centre.x > 180 { centre.x -= 360 }; while centre.x < -180 { centre.x += 360 } }
}

/// A small map for the Map collection's cover: land and a dot for each place.
struct MiniMap: View {
    let places: [[Double]]
    var body: some View {
        Canvas { c, size in
            let f = Frame(size: size, zoom: 1, centre: CGPoint(x: 10, y: 10))
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.sea))
            var land = Path(); for r in WorldLand.rings { guard let first = r.first else { continue }; land.move(to: f.point(first.x, first.y)); for q in r.dropFirst() { land.addLine(to: f.point(q.x, q.y)) }; land.closeSubpath() }
            c.fill(land, with: .color(.land))
            for p in places { let s = f.point(p[1], p[0]); c.fill(Path(ellipseIn: CGRect(x: s.x - 4, y: s.y - 4, width: 8, height: 8)), with: .color(.white)); c.fill(Path(ellipseIn: CGRect(x: s.x - 2.8, y: s.y - 2.8, width: 5.6, height: 5.6)), with: .color(Color.coralFill)) }
        }.accessibilityHidden(true)
    }
}
