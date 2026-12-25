import MapKit
import SwiftUI

/// The world's land, from Natural Earth (public domain), carried inside the app.
/// The private map is drawn on this phone from it, so no map service learns where your photos were taken.
enum WorldLand {
    static let rings: [[CGPoint]] = {
        guard let u = Bundle.main.url(forResource: "land", withExtension: "json"), let d = try? Data(contentsOf: u),
              let raw = try? JSONDecoder().decode([[Int]].self, from: d) else { return [] }
        return raw.map { r in stride(from: 0, to: r.count - 1, by: 2).map { CGPoint(x: Double(r[$0]) / 10, y: Double(r[$0 + 1]) / 10) } }
    }()
}

/// The Earth's colours, painted on the phone: deep ocean, lighter shallows, and land by climate from the poles to the tropics.
enum EarthPaint {
    static let deep = Color(light: 0x1F5F8B, dark: 0x0B2A47), open = Color(light: 0x3E8DB8, dark: 0x14466C), shallow = Color(light: 0x7CC4D6, dark: 0x2B7290)
    /// Land by latitude, north to south: ice, tundra, forest, dry plains, desert, tropics, and back again.
    static let landStops: [(Double, Color)] = [
        (90, Color(light: 0xF4F8FA, dark: 0xC9D4DB)), (70, Color(light: 0xE3ECEA, dark: 0xA9B8B6)), (62, Color(light: 0x8FA77A, dark: 0x5E7250)),
        (50, Color(light: 0x4F8A45, dark: 0x3A6534)), (38, Color(light: 0x8CA35A, dark: 0x667640)), (30, Color(light: 0xD8C08A, dark: 0x9C8760)),
        (20, Color(light: 0xE2C68E, dark: 0xA38D62)), (10, Color(light: 0x6FA04C, dark: 0x4D7336)), (0, Color(light: 0x2E7D3A, dark: 0x22592A)),
        (-12, Color(light: 0x4C9145, dark: 0x376833)), (-24, Color(light: 0xD3B97F, dark: 0x988459)), (-34, Color(light: 0x93A85E, dark: 0x6B7A43)),
        (-48, Color(light: 0x5E8F50, dark: 0x42663A)), (-60, Color(light: 0xB9C7BE, dark: 0x8796A0)), (-90, Color(light: 0xF7FAFC, dark: 0xD0D9E0))]
    static let seaStops: [(Double, Color)] = [(90, deep), (55, open), (0, Color(light: 0x2C83B0, dark: 0x103E62)), (-55, open), (-90, deep)]
    static func gradient(_ stops: [(Double, Color)]) -> Gradient { Gradient(stops: stops.map { .init(color: $0.1, location: (90 - $0.0) / 180) }) }
    /// Paints the world into a canvas, using a projection from longitude and latitude to the screen.
    static func paint(_ c: GraphicsContext, size: CGSize, top: CGPoint, bottom: CGPoint, shifts: [Double] = [0], point: (Double, Double) -> CGPoint) {
        c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(gradient(seaStops), startPoint: top, endPoint: bottom))
        var land = Path()
        for shift in shifts { for r in WorldLand.rings { guard let first = r.first else { continue }; land.move(to: point(first.x + shift, first.y)); for q in r.dropFirst() { land.addLine(to: point(q.x + shift, q.y)) }; land.closeSubpath() } }
        // Shallow water along every coast, then the land on top.
        let wide = max(1.5, min(10, size.width / 45))
        c.stroke(land, with: .color(shallow.opacity(0.5)), style: StrokeStyle(lineWidth: wide, lineJoin: .round))
        c.stroke(land, with: .color(shallow.opacity(0.85)), style: StrokeStyle(lineWidth: wide * 0.4, lineJoin: .round))
        c.fill(land, with: .linearGradient(gradient(landStops), startPoint: top, endPoint: bottom))
        c.stroke(land, with: .color(.black.opacity(0.18)), lineWidth: 0.5)
    }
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
/// The map in Collections: Apple's detailed map unless the person chose the one drawn on the phone.
struct PhotoMapView: View {
    @AppStorage("map.detailed") private var detailed = true
    var body: some View { if detailed { DetailedMapView() } else { PrivateMapView() } }
}

/// Apple's satellite map with names of countries, states, cities and streets as you zoom, and a globe when zoomed out.
/// Apple's servers learn which areas are loaded, under rotating random identifiers; no photo or exact place is sent.
struct DetailedMapView: View {
    @Environment(VaultStore.self) private var store
    @State private var camera: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var size = CGSize(width: 390, height: 700)
    @State private var open: Pin?
    @State private var fitted = false
    struct Pin: Identifiable { let id: String; let items: [VaultItem]; let at: CLLocationCoordinate2D }
    private var placed: [VaultItem] { store.visible.filter { $0.place != nil }.sorted { $0.createdAt > $1.createdAt } }
    var body: some View {
        GeometryReader { g in
            Map(position: $camera) {
                ForEach(pins) { p in
                    Annotation("", coordinate: p.at, anchor: .center) {
                        Button { open = p } label: { MapBubble(items: p.items) }.buttonStyle(.plain)
                            .accessibilityLabel(String.inflect("^[\(p.items.count) photo](inflect: true), taken \(p.items[0].createdAt.formatted(date: .abbreviated, time: .omitted))")).accessibilityIdentifier("map-bunch")
                    }.annotationTitles(.hidden)
                }
            }
            .mapStyle(.hybrid(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControls { MapCompass(); MapPitchToggle(); MapScaleView() }
            .onMapCameraChange(frequency: .onEnd) { region = $0.region }
            .onAppear { size = g.size; if !fitted { fitted = true; fit(all: false) } }.onChange(of: g.size) { _, n in size = n }
            .overlay { if placed.isEmpty { MapEmpty(detailed: true) } }
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Map").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar).toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Show all", systemImage: "scope") { withAnimation(.snappy) { fit(all: true) } } } }
        .sheet(item: $open) { p in MapPhotos(items: p.items) { open = nil } }
    }
    /// Nearby photos join into one bubble at the zoom you're at, so the map stays readable.
    private var pins: [Pin] {
        guard let r = region, size.width > 0 else { return placed.compactMap { i in i.place.map { Pin(id: i.id.uuidString, items: [i], at: .init(latitude: $0[0], longitude: $0[1])) } } }
        let lonCell = r.span.longitudeDelta / size.width * 62, latCell = r.span.latitudeDelta / size.height * 62
        var groups: [String: [VaultItem]] = [:], order: [String] = []
        for i in placed { guard let p = i.place else { continue }
            let key = "\(Int((p[1] / max(lonCell, 1e-6)).rounded(.down))),\(Int((p[0] / max(latCell, 1e-6)).rounded(.down)))"
            if groups[key] == nil { order.append(key) }; groups[key, default: []].append(i) }
        return order.map { k in let g = groups[k]!, ps = g.compactMap(\.place)
            return Pin(id: k + g[0].id.uuidString, items: g, at: .init(latitude: ps.map { $0[0] }.reduce(0, +) / Double(ps.count), longitude: ps.map { $0[1] }.reduce(0, +) / Double(ps.count))) }
    }
    /// Starts framed on where your photos are.
    private func fit(all: Bool) {
        let ps = placed.compactMap(\.place); guard !ps.isEmpty else { camera = .automatic; return }
        if all { camera = .automatic; return }
        camera = .region(Self.home(ps))
    }
    /// The area around the middle photo: the photos near it, never more than a continent wide.
    static func home(_ ps: [[Double]]) -> MKCoordinateRegion {
        let lats = ps.map { $0[0] }.sorted(), lons = ps.map { $0[1] }.sorted()
        let c = CLLocationCoordinate2D(latitude: lats[lats.count / 2], longitude: lons[lons.count / 2])
        let near = ps.filter { abs($0[0] - c.latitude) < 20 && abs($0[1] - c.longitude) < 25 }
        let dLat = (near.map { abs($0[0] - c.latitude) }.max() ?? 0) * 2.6, dLon = (near.map { abs($0[1] - c.longitude) }.max() ?? 0) * 2.6
        return MKCoordinateRegion(center: c, span: .init(latitudeDelta: min(45, max(0.02, dLat)), longitudeDelta: min(55, max(0.02, dLon))))
    }
}

/// A bubble of photos taken near each other: the newest on top and how many.
struct MapBubble: View {
    let items: [VaultItem]
    var body: some View {
        Thumb(item: items[0]).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
            .overlay(alignment: .topTrailing) { if items.count > 1 { Text(items.count.formatted()).font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22).background(Color.coralFill, in: .capsule).overlay { Capsule().strokeBorder(.white, lineWidth: 1.5) }.offset(x: 8, y: -8) } }
            .frame(minWidth: 60, minHeight: 60)
    }
}

/// The photos in one bubble.
struct MapPhotos: View {
    let items: [VaultItem], done: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView { ItemGrid(items: items.reversed(), selecting: false, selection: .constant([])) }
                .navigationTitle(String.inflect("^[\(items.count) photo](inflect: true)")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
                .paperBackground()
        }.modifier(ViewerHosting()).presentationDetents([.medium, .large])
    }
}

struct MapEmpty: View {
    let detailed: Bool
    var body: some View {
        ContentUnavailableView("No places yet", systemImage: "map", description: Text(detailed ? "Photos taken with location turned on appear here. The map comes from Apple; your photos and their places stay in your vault." : "Photos taken with location turned on appear here. This map is drawn on your phone, so where they were taken is never sent anywhere."))
            .padding(28).background(.regularMaterial, in: .rect(cornerRadius: 24)).padding(30)
    }
}

/// The map drawn entirely on the phone, for people who'd rather no map service is asked anything.
struct PrivateMapView: View {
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
                    EarthPaint.paint(c, size: g.size, top: f.point(0, 90), bottom: f.point(0, -90), shifts: [-360, 0, 360]) { f.point($0, $1) }
                    // Faint lines of latitude and longitude, as on a globe.
                    var lines = Path(); for lat in stride(from: -60.0, through: 60, by: 30) { lines.move(to: f.point(-540, lat)); lines.addLine(to: f.point(540, lat)) }
                    for lon in stride(from: -540.0, through: 540, by: 30) { lines.move(to: f.point(lon, 85)); lines.addLine(to: f.point(lon, -85)) }
                    c.stroke(lines, with: .color(.white.opacity(0.12)), lineWidth: 0.5)
                }
                ForEach(bunches(f)) { b in
                    Button { open = b } label: { MapBubble(items: b.items) }.buttonStyle(.plain).position(b.at)
                        .accessibilityLabel(String.inflect("^[\(b.items.count) photo](inflect: true), taken \(b.items[0].createdAt.formatted(date: .abbreviated, time: .omitted))")).accessibilityIdentifier("map-bunch")
                }
                if placed.isEmpty { MapEmpty(detailed: false) }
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
        .sheet(item: $open) { b in MapPhotos(items: b.items) { open = nil } }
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
            EarthPaint.paint(c, size: size, top: f.point(0, 90), bottom: f.point(0, -90)) { f.point($0, $1) }
            for p in places { let s = f.point(p[1], p[0]); c.fill(Path(ellipseIn: CGRect(x: s.x - 4, y: s.y - 4, width: 8, height: 8)), with: .color(.white)); c.fill(Path(ellipseIn: CGRect(x: s.x - 2.8, y: s.y - 2.8, width: 5.6, height: 5.6)), with: .color(Color.coralFill)) }
        }.accessibilityHidden(true)
    }
}
