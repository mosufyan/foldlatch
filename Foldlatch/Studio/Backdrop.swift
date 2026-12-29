import AVFoundation

/// Plays a streamed video's music and other sounds, without its voices, in step with the picture while the page itself is quiet.
@MainActor final class Backdrop {
    private let sound: StreamSound
    let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode(), pace = AVAudioUnitTimePitch()
    private let format = AVAudioFormat(standardFormatWithSampleRate: StreamSound.full, channels: 2)!
    /// Where in the video the node began, and how far it has been given sound.
    private var from: Double?, given = 0.0, off = 0

    init(_ s: StreamSound) {
        sound = s; engine.attach(node); engine.attach(pace)
        engine.connect(node, to: pace, format: format); engine.connect(pace, to: engine.mainMixerNode, format: format)
    }
    /// Called ten times a second with the moment on screen.
    /// Whether something is really being played, which is when the page may go quiet.
    var sounding: Bool { from != nil && engine.isRunning && node.isPlaying }
    func tick(_ t: Double, playing: Bool, rate: Double, hush: Bool) {
        guard playing else { rest(); return }
        engine.mainMixerNode.outputVolume = hush ? 0 : 1; pace.rate = Float(min(max(rate, 0.25), 4))
        if let f = from {
            if !engine.isRunning { rest() }
            else if let r = node.lastRenderTime, r.isSampleTimeValid, let p = node.playerTime(forNodeTime: r) {
                let at = f + Double(p.sampleTime) / p.sampleRate
                // The page's clock is a little uneven, so only a real slip is put right.
                off = abs(at - t) > 0.15 ? off + 1 : 0
                if off >= 3 || at > given + 0.05 { rest() }
            }
        }
        if from == nil {
            guard sound.background(from: t, seconds: 0.4).left.count > Int(0.35 * StreamSound.full) else { return }
            if !engine.isRunning { do { try Self.session(); try engine.start() } catch { return } }
            from = t; given = t; fill(t); node.play()
        } else { fill(t) }
    }
    private func fill(_ t: Double) {
        while given < t + 1.5 {
            let x = sound.background(from: given, seconds: 0.5), n = x.left.count
            guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let c = b.floatChannelData else { return }
            b.frameLength = AVAudioFrameCount(n); c[0].update(from: x.left, count: n); c[1].update(from: x.right, count: n)
            node.scheduleBuffer(b); given += Double(n) / StreamSound.full
        }
    }
    static func session() throws { let s = AVAudioSession.sharedInstance(); try s.setCategory(.playback, options: [.mixWithOthers]); try s.setActive(true) }
    func rest() { if from != nil { node.stop() }; from = nil; off = 0 }
    func stop() { rest(); if engine.isRunning { engine.stop() } }
}
