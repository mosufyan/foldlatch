import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct FoldlatchWidgetBundle: WidgetBundle { var body: some Widget { ActionsWidget(); VaultLiveActivity(); CameraControl(); VoiceControl(); OpenControl() } }

// The app's own colours (Theme.swift): coral as it is on dark, and night.
private let coral = Color(red: 1, green: 0x8A / 255, blue: 0x70 / 255), night = Color(red: 0x19 / 255, green: 0x1A / 255, blue: 0x35 / 255)
/// The logo, in one colour when the Home Screen is tinted or clear.
struct Mark: View {
    @Environment(\.widgetRenderingMode) private var mode
    var size: CGFloat = 26
    var body: some View { FoldMark(size: size, plain: mode != .fullColor) }
}

struct Entry: TimelineEntry { let date: Date }
struct Provider: TimelineProvider {
    func placeholder(in c: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in c: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in c: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry(date: .now)], policy: .never)) }
}
/// Shortcuts only. There is nothing about the vault here to leak.
struct ActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "actions", provider: Provider()) { _ in ActionsView().containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.34), night], startPoint: .top, endPoint: .bottom) } }
            .configurationDisplayName("Quick add").description("Add something to your vault. It opens locked.").supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}
struct ActionsView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryCircular: ZStack { AccessoryWidgetBackground(); Image(systemName: "camera.fill").font(.title2) }.widgetURL(URL(string: "foldlatch://camera")).accessibilityLabel("Take a private photo")
        case .accessoryRectangular: Label("Add to Foldlatch", systemImage: "plus.square").font(.headline).widgetURL(URL(string: "foldlatch://import"))
        case .systemSmall: VStack(alignment: .leading) { Mark(size: 40); Spacer(); Text("Fold something away").font(.system(.headline, design: .serif)) }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).widgetURL(URL(string: "foldlatch://import"))
        default: HStack(spacing: 12) { ForEach([("import", "photo.badge.plus", "Photos"), ("camera", "camera", "Camera"), ("scan", "doc.viewfinder", "Scan"), ("voice", "waveform", "Voice")], id: \.0) { a in Link(destination: URL(string: "foldlatch://\(a.0)")!) { VStack(spacing: 8) { Image(systemName: a.1).font(.title2).foregroundStyle(coral); Text(a.2).font(.subheadline.weight(.medium)) }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.1), in: .rect(cornerRadius: 16)) } } }
        }
    }
}

struct VaultLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VaultActivity.self) { c in
            HStack(spacing: 14) { Mark(size: 34); Status(state: c.state.state); Spacer(); LockButton() }.foregroundStyle(.white).padding().activityBackgroundTint(night)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Mark(size: 34).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.center) { Status(state: c.state.state) }
                DynamicIslandExpandedRegion(.trailing) { LockButton() }
            } compactLeading: { Mark(size: 20) } compactTrailing: { Compact(state: c.state.state) } minimal: { Mark(size: 18) }.keylineTint(coral)
        }
    }
}
struct Status: View { let state: VaultActivity.State
    var body: some View { switch state {
        case .open: Text("Open").font(.headline)
        case .locking(let d): VStack(alignment: .leading) { Text("Locking").font(.headline); Text(timerInterval: .now...max(.now, d), countsDown: true).font(.subheadline.monospacedDigit()) }
        case .working(let n, let t): VStack(alignment: .leading) { Text("Working").font(.headline); ProgressView(value: Double(n), total: Double(max(1, t))).tint(coral) }
    } } }
struct Compact: View { let state: VaultActivity.State
    var body: some View { switch state {
        case .open: Image(systemName: "lock.open").foregroundStyle(coral)
        case .locking(let d): Text(timerInterval: .now...max(.now, d), countsDown: true).monospacedDigit().frame(width: 38).foregroundStyle(coral)
        case .working(let n, let t): ProgressView(value: Double(n), total: Double(max(1, t))).progressViewStyle(.circular).tint(coral)
    } } }
struct LockButton: View { var body: some View { Button(intent: LockVaultIntent()) { Label("Lock", systemImage: "lock.fill").labelStyle(.iconOnly) }.tint(coral).buttonBorderShape(.circle).accessibilityLabel("Lock vault") } }

struct CameraControl: ControlWidget { var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "camera") { ControlWidgetButton(action: VaultCameraIntent()) { Label("Private Photo", systemImage: "camera") } }.displayName("Private Photo") } }
struct VoiceControl: ControlWidget { var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "voice") { ControlWidgetButton(action: VoiceNoteIntent()) { Label("Voice Note", systemImage: "waveform") } }.displayName("Private Voice Note") } }
struct OpenControl: ControlWidget { var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "open") { ControlWidgetButton(action: OpenVaultIntent()) { Label("Open Vault", systemImage: "lock.open") } }.displayName("Open Vault") } }
