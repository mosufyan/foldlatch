import AudioToolbox
import AVFoundation
import Synchronization

/// Takes the voices out of a soundtrack and leaves the music and everything else, on this phone, as it plays.
/// What comes out is `lag` samples behind what went in. Used from one thread at a time; allocates nothing once made.
final class VoiceSplit: @unchecked Sendable {
    typealias Lane = UnsafeMutablePointer<Float>
    let channels: Int, most: Int, lag: Int
    private let unit: AudioUnit, voice: UnsafeMutableAudioBufferListPointer
    private let feed: [Lane], late: [Lane], out: [Lane]
    private let ring: Int
    private var head = 0, clock = 0.0

    init?(rate: Double, channels: Int, most: Int) {
        guard (1...2).contains(channels), (8_000...96_000).contains(rate), (1...16_384).contains(most) else { return nil }
        var d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let c = AudioComponentFindNext(nil, &d), AudioComponentInstanceNew(c, &made) == noErr, let made else { return nil }
        var f = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var n = UInt32(most), wait = 0.0, size = UInt32(MemoryLayout<Float64>.size); let fs = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitSetProperty(made, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, fs) == noErr,
              AudioUnitSetProperty(made, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &f, fs) == noErr,
              AudioUnitSetProperty(made, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &n, 4) == noErr,
              AudioUnitSetParameter(made, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0) == noErr,
              AudioUnitSetParameter(made, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, AudioUnitParameterValue(kAUSoundIsolationSoundType_Voice), 0) == noErr,
              AudioUnitInitialize(made) == noErr,
              AudioUnitGetProperty(made, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &wait, &size) == noErr, (0...1).contains(wait) else { AudioComponentInstanceDispose(made); return nil }
        func lanes(_ n: Int) -> [Lane] { (0..<channels).map { _ in let p = Lane.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p } }
        unit = made; self.channels = channels; self.most = most; lag = Int((wait * rate).rounded()); ring = lag + most
        feed = lanes(most); late = lanes(lag + most); out = lanes(most); voice = AudioBufferList.allocate(maximumBuffers: channels)
        var pull = AURenderCallbackStruct(inputProc: { me, _, _, _, n, list in
            let me = Unmanaged<VoiceSplit>.fromOpaque(me).takeUnretainedValue()
            guard let list, Int(n) <= me.most else { return kAudioUnitErr_TooManyFramesToProcess }
            for (k, b) in UnsafeMutableAudioBufferListPointer(list).enumerated() where k < me.channels { b.mData?.copyMemory(from: me.feed[k], byteCount: Int(n) * 4) }
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(made, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &pull, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
    }
    deinit {
        AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit); free(voice.unsafeMutablePointer)
        for p in feed + late + out { p.deallocate() }
    }
    func reset() { AudioUnitReset(unit, kAudioUnitScope_Global, 0); clock = 0; head = 0; for p in late { p.update(repeating: 0, count: ring) } }

    /// Puts the sound without its voices into `to`, which may be `from`. False if it couldn't, leaving `to` alone.
    func run(_ from: [Lane], _ n: Int, to: [Lane]) -> Bool {
        guard n > 0, n <= most, from.count == channels, to.count == channels else { return false }
        for k in 0..<channels { feed[k].update(from: from[k], count: n); voice[k] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: UnsafeMutableRawPointer(out[k])) }
        var flags = AudioUnitRenderActionFlags(), t = AudioTimeStamp(); t.mSampleTime = clock; t.mFlags = .sampleTimeValid
        guard AudioUnitRender(unit, &flags, &t, 0, UInt32(n), voice.unsafeMutablePointer) == noErr else { return false }
        clock += Double(n)
        for k in 0..<channels {
            guard let v = voice[k].mData?.assumingMemoryBound(to: Float.self) else { return false }
            let ringed = late[k], new = feed[k], dst = to[k]; var h = head
            for i in 0..<n {
                ringed[h] = new[i]; var b = h - lag; if b < 0 { b += ring }
                dst[i] = ringed[b] - v[i]; h += 1; if h == ring { h = 0 }
            }
        }
        head = (head + n) % ring
        return true
    }
}

/// The same for a video file that iOS itself is playing: sits on its sound and, while `on`, lets everything but the voices through.
final class VoiceTap: @unchecked Sendable {
    let on = Atomic<Bool>(false)
    /// Set once voices really are being taken out, so the sound is only left at full loudness when they are.
    let works = Atomic<Bool>(false)
    private var split: VoiceSplit?, share: Float = 0, step: Float = 0, warm = 0
    private var dry: [VoiceSplit.Lane] = [], wet: [VoiceSplit.Lane] = [], room = 0

    /// Nil where the sound can't be reached this way, such as one with more than two channels.
    static func fit(_ tap: VoiceTap, to asset: AVAsset) async -> AVAudioMix? {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        var calls = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(tap).toOpaque(),
            init: { _, info, store in store.pointee = info },
            finalize: { t in Unmanaged<VoiceTap>.fromOpaque(MTAudioProcessingTapGetStorage(t)).release() },
            prepare: { t, most, f in Unmanaged<VoiceTap>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().prepare(Int(most), f.pointee) },
            unprepare: { t in Unmanaged<VoiceTap>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().drop() },
            process: { t, n, _, list, got, flags in
                guard MTAudioProcessingTapGetSourceAudio(t, n, list, flags, nil, got) == noErr else { return }
                Unmanaged<VoiceTap>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().work(UnsafeMutableAudioBufferListPointer(list), got.pointee)
            })
        var made: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PreEffects, &made) == noErr, let made else { Unmanaged.passUnretained(tap).release(); return nil }
        let p = AVMutableAudioMixInputParameters(track: track); p.audioTapProcessor = made
        let mix = AVMutableAudioMix(); mix.inputParameters = [p]; return mix
    }
    private func prepare(_ most: Int, _ f: AudioStreamBasicDescription) {
        drop()
        let apart = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 || f.mChannelsPerFrame == 1
        guard f.mFormatID == kAudioFormatLinearPCM, f.mFormatFlags & kAudioFormatFlagIsFloat != 0, f.mBitsPerChannel == 32, apart else { return }
        split = VoiceSplit(rate: f.mSampleRate, channels: Int(f.mChannelsPerFrame), most: most); step = Float(1 / (0.15 * f.mSampleRate)); share = 0; warm = 0
        guard let s = split else { return }
        room = most; for _ in 0..<s.channels { let a = VoiceSplit.Lane.allocate(capacity: most), b = VoiceSplit.Lane.allocate(capacity: most); a.initialize(repeating: 0, count: most); b.initialize(repeating: 0, count: most); dry.append(a); wet.append(b) }
    }
    private func drop() { split = nil; for p in dry + wet { p.deallocate() }; dry = []; wet = []; room = 0; works.store(false, ordering: .relaxed) }
    private func work(_ list: UnsafeMutableAudioBufferListPointer, _ n: Int) {
        let want = on.load(ordering: .relaxed)
        guard let split, n > 0, n <= room, list.count == split.channels, want || share > 0 else { if warm > 0 { warm = 0; split?.reset() }; works.store(false, ordering: .relaxed); return }
        for k in 0..<split.channels { guard let d = list[k].mData, Int(list[k].mDataByteSize) >= n * 4 else { return }; dry[k].update(from: d.assumingMemoryBound(to: Float.self), count: n) }
        guard split.run(dry, n, to: wet) else { works.store(false, ordering: .relaxed); return }
        warm += n
        // The first moments out are still empty, so the original carries on until they have passed.
        let ready = warm > split.lag + 2_048, goal: Float = want && ready ? 1 : 0, from = share
        for k in 0..<split.channels {
            let d = list[k].mData!.assumingMemoryBound(to: Float.self), w = wet[k]; var s = from
            for i in 0..<n { if s < goal { s = min(goal, s + step) } else if s > goal { s = max(goal, s - step) }; d[i] = d[i] * (1 - s) + w[i] * s }
            share = s
        }
        works.store(want && share > 0, ordering: .relaxed)
    }
}
