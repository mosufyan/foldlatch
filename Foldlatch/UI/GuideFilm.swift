import SwiftUI
import AVFoundation

/// The Guide's films: recordings of the real app, shipped inside it, so nothing is fetched and nothing is learned about what you read.
enum GuideFilm {
    static func url(_ id: String, dark: Bool, in bundle: Bundle = .main) -> URL? {
        (dark ? bundle.url(forResource: "guide-\(id)-dark", withExtension: "mp4") : nil) ?? bundle.url(forResource: "guide-\(id)", withExtension: "mp4")
    }
    /// Where each film's later steps begin, as parts of its length, noted while it was recorded.
    static let noted: [String: [Double]] = {
        guard let u = Bundle.main.url(forResource: "guide-steps", withExtension: "json"), let d = try? Data(contentsOf: u), let all = try? JSONDecoder().decode([String: [Double]].self, from: d) else { return [:] }
        return all
    }()
    static func marks(_ id: String, dark: Bool, steps: Int) -> [Double] { usable((dark ? noted["\(id)-dark"] : nil) ?? noted[id] ?? [], steps: steps) }
    /// Marks are used only when they make sense: in order, inside the film, and no more than the steps after the first.
    static func usable(_ m: [Double], steps: Int) -> [Double] { !m.isEmpty && m.count < steps && m == m.sorted() && m.allSatisfy { $0.isFinite && (0...1).contains($0) } ? m : [] }
    /// The step a moment belongs to. Without marks, a film is its steps in equal parts.
    static func step(at t: Double, of length: Double, steps: Int, marks: [Double] = []) -> Int {
        guard steps > 0, length.isFinite, length > 0, t.isFinite else { return 0 }
        let m = usable(marks, steps: steps); if !m.isEmpty { let part = t / length; return min(steps - 1, m.filter { $0 <= part }.count) }
        return min(steps - 1, max(0, Int(t / length * Double(steps))))
    }
    /// Where a step begins.
    static func start(of step: Int, length: Double, steps: Int, marks: [Double] = []) -> Double {
        guard steps > 0, length.isFinite, length > 0 else { return 0 }
        let n = min(steps - 1, max(0, step)), m = usable(marks, steps: steps)
        if !m.isEmpty { return n == 0 ? 0 : length * m[min(n, m.count) - 1] }
        return length * Double(n) / Double(steps)
    }
}

/// Plays one film over and over without sound, and says which step is showing. Choosing a step jumps to it.
struct FilmStage: UIViewRepresentable {
    let url: URL
    let playing: Bool
    let steps: Int
    var marks: [Double] = []
    @Binding var step: Int

    func makeCoordinator() -> Keeper { Keeper() }
    func makeUIView(context: Context) -> Screen {
        let v = Screen(); v.isAccessibilityElement = false
        let step = $step
        context.coordinator.begin(url, on: v, steps: steps, marks: marks, told: step.wrappedValue) { n in if step.wrappedValue != n { step.wrappedValue = n } }
        return v
    }
    func updateUIView(_ v: Screen, context: Context) { context.coordinator.set(url: url, marks: marks, playing: playing, step: step) }
    static func dismantleUIView(_ v: Screen, coordinator: Keeper) { coordinator.close() }

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var film: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    @MainActor final class Keeper {
        private let player = AVPlayer()
        private var url: URL?
        private var watch: Any?
        private var end: NSObjectProtocol?
        private var steps = 1
        private var marks: [Double] = []
        private var told = 0
        private var tell: (Int) -> Void = { _ in }
        private var length: Double { let d = player.currentItem?.duration.seconds ?? 0; return d.isFinite ? d : 0 }

        func begin(_ url: URL, on v: Screen, steps: Int, marks: [Double], told: Int, tell: @escaping (Int) -> Void) {
            self.steps = steps; self.marks = marks; self.told = told; self.tell = tell
            player.isMuted = true; player.allowsExternalPlayback = false; player.preventsDisplaySleepDuringVideoPlayback = false; player.actionAtItemEnd = .none
            v.film.player = player; v.film.videoGravity = .resizeAspect
            load(url)
            watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in
                MainActor.assumeIsolated { guard let self, self.player.rate > 0 else { return }; let n = GuideFilm.step(at: t.seconds, of: self.length, steps: self.steps, marks: self.marks); if n != self.told { self.told = n; self.tell(n) } }
            }
        }
        private func load(_ url: URL) {
            self.url = url; if let end { NotificationCenter.default.removeObserver(end) }
            let item = AVPlayerItem(url: url); player.replaceCurrentItem(with: item)
            end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { guard let self else { return }; self.player.seek(to: .zero); if self.told != 0 { self.told = 0; self.tell(0) } }
            }
        }
        func set(url: URL, marks: [Double], playing: Bool, step: Int) {
            self.marks = marks; if url != self.url { load(url) } // light and dark have their own recording
            if step != told { told = step; player.seek(to: CMTime(seconds: GuideFilm.start(of: step, length: length, steps: steps, marks: marks), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            if playing { if player.rate == 0 { player.play() } } else if player.rate != 0 { player.pause() }
        }
        func close() { player.pause(); if let watch { player.removeTimeObserver(watch) }; watch = nil; if let end { NotificationCenter.default.removeObserver(end) }; end = nil; player.replaceCurrentItem(with: nil) }
    }
}
