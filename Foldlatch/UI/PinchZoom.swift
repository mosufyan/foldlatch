import AVFoundation
import SwiftUI

/// Pinch to zoom up to six times, drag to look around, double-tap to zoom in or back out.
/// It stays zoomed until you zoom out, and never lets the picture slide off the screen.
/// Anything in `fixed` sits on top unzoomed, and pinches that start on it still zoom the picture.
struct ZoomBox<Content: View, Fixed: View>: View {
    var most = 6.0
    @ViewBuilder let content: Content
    @ViewBuilder var fixed: Fixed
    @State private var scale = 1.0
    @State private var settled = 1.0
    @State private var offset = CGSize.zero
    @State private var moved = CGSize.zero
    var body: some View {
        GeometryReader { g in
            ZStack {
                content.frame(width: g.size.width, height: g.size.height).scaleEffect(scale).offset(offset).clipped()
                fixed
            }
            .frame(width: g.size.width, height: g.size.height).contentShape(.rect)
            .simultaneousGesture(MagnifyGesture().onChanged { v in scale = min(most, max(1, settled * v.magnification)); offset = keep(offset, g.size) }
                .onEnded { _ in settled = scale; if scale < 1.05 { withAnimation(.snappy) { reset() } } else { moved = offset } })
            .simultaneousGesture(DragGesture().onChanged { v in offset = keep(CGSize(width: moved.width + v.translation.width, height: moved.height + v.translation.height), g.size) }.onEnded { _ in moved = offset }, including: scale > 1 ? .all : .subviews)
            .onTapGesture(count: 2) { withAnimation(.snappy) { if scale > 1 { reset() } else { scale = 2.5; settled = 2.5 } }; Haptic.tap() }
            .accessibilityZoomAction { a in withAnimation(.snappy) { scale = min(most, max(1, scale + (a.direction == .zoomIn ? 1 : -1))); settled = scale; offset = keep(offset, g.size); moved = offset } }
        }
    }
    private func reset() { scale = 1; settled = 1; offset = .zero; moved = .zero }
    /// How far it may slide: only as far as the zoomed picture reaches past the edge.
    private func keep(_ o: CGSize, _ s: CGSize) -> CGSize {
        let x = s.width * (scale - 1) / 2, y = s.height * (scale - 1) / 2
        return CGSize(width: min(x, max(-x, o.width)), height: min(y, max(-y, o.height)))
    }
}
extension View { func pinchZoom(most: Double = 6) -> some View { ZoomBox(most: most) { self } fixed: { EmptyView() } } }

/// A video in the viewer: zoomable, with its own controls so zooming never fights them.
struct VideoStage: View {
    let player: AVPlayer
    let tap: () -> Void
    @State private var playing = false
    @State private var now = 0.0
    @State private var length = 0.0
    @State private var scrubbing: Double?
    @State private var muted = false
    private let clock = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
    var body: some View {
        ZoomBox { FilmLayer(player: player).accessibilityHidden(true) } fixed: {
            if !playing { Button("Play", systemImage: "play.fill") { toggle() }.labelStyle(.iconOnly).font(.system(size: 30)).foregroundStyle(.white).frame(width: 76, height: 76).glassEffect(.regular.interactive(), in: .circle).accessibilityIdentifier("video-play") }
        }
        .onTapGesture { tap() }.accessibilityElement(children: .contain).accessibilityLabel("Video").accessibilityHint("Pinch or double-tap to zoom.").accessibilityIdentifier("video-stage")
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") { toggle() }.labelStyle(.iconOnly).frame(width: 36, height: 36)
                Text(time(scrubbing ?? now)).monospacedDigit()
                Slider(value: .init(get: { scrubbing ?? now }, set: { scrubbing = $0; player.seek(to: CMTime(seconds: $0, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }), in: 0...max(length, 0.1)) { Text("Position") } onEditingChanged: { if !$0 { now = scrubbing ?? now; scrubbing = nil } }
                Text(time(length)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                Button(muted ? "Sound off" : "Sound on", systemImage: muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { muted.toggle(); player.isMuted = muted; Haptic.tap() }.labelStyle(.iconOnly).frame(width: 36, height: 36)
            }.font(.footnote.weight(.medium)).foregroundStyle(.white).tint(.white).buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 6).glassEffect(.regular, in: .capsule).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .onReceive(clock) { _ in
            let t = player.currentTime().seconds; if t.isFinite, scrubbing == nil { now = t }
            if let d = player.currentItem?.duration.seconds, d.isFinite { length = d }
            playing = player.timeControlStatus != .paused
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { n in if n.object as? AVPlayerItem === player.currentItem { player.seek(to: .zero); playing = false } }
    }
    private func toggle() { if playing { player.pause() } else { player.play() }; playing.toggle(); Haptic.tap() }
    private func time(_ s: Double) -> String { Duration.seconds(max(0, s)).formatted(.time(pattern: .minuteSecond)) }
}
