import AVFoundation
import Foundation
import Translation

/// What the player listens, translates and speaks with. The phone's own, unless a test stands in.
struct TalkParts {
    var can: (TalkLanguage) async -> Bool = Listener.can
    var installed: (TalkLanguage) async -> Bool = Listener.installed
    var prepare: (TalkLanguage) async throws -> Void = Listener.prepare
    var hear: @Sendable ([Float], Double, TalkLanguage) async throws -> Listener.Heard = { try await Listener.hear($0, rate: $1, in: $2) }
    var hasVoice: (TalkLanguage) -> Bool = { AVSpeechSynthesisVoice(language: $0.voice) != nil }
    /// A fixed translator in place of Apple's.
    var translate: ((String, TalkLanguage) async throws -> String)?
}

/// Spoken audio and subtitles in another language, for the browser's player.
/// Everything is worked out on this phone and forgotten when the player closes.
@MainActor @Observable final class BrowserTalk {
    var choice = TalkChoice() { didSet { if choice != oldValue, !quiet { changed(from: oldValue) } } }
    private(set) var spoken: TalkLanguage?
    private(set) var subtitle: String?
    private(set) var status: String?
    /// Set when translation stopped and the original sound is back.
    private(set) var problem: String?
    private(set) var canRetry = false
    /// Languages this iPhone can recognise. Nil until looked up.
    private(set) var hearable: Set<TalkLanguage>?
    /// Asks iOS for a translation language that isn't on the phone yet.
    var asking: TranslationSession.Configuration?

    @ObservationIgnored var now: () -> Double = { 0 }
    @ObservationIgnored var lower: (Bool) -> Void = { _ in }
    /// Turns the sound on, for when a voice is picked while the video is muted. Sites often start videos muted by themselves.
    @ObservationIgnored var loud: () -> Void = {}
    @ObservationIgnored var film: (() -> AVAsset)?
    @ObservationIgnored weak var page: PageVideo?
    @ObservationIgnored var hint = ""
    @ObservationIgnored var hush = false { didSet { if hush { voice.stopSpeaking(at: .immediate) } } }
    @ObservationIgnored let parts: TalkParts

    @ObservationIgnored private var track = TalkTrack()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var quiet = false
    @ObservationIgnored private var last = TalkChoice()
    @ObservationIgnored private var missed = 0
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var voices: [TalkLanguage: AVSpeechSynthesisVoice] = [:]
    @ObservationIgnored private var saying: TalkLine?
    @ObservationIgnored private var sessions: [TalkLanguage: TranslationSession] = [:]
    @ObservationIgnored private var via: [TalkLanguage: TranslationSession] = [:]
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var live: [Float] = []
    @ObservationIgnored private var liveRate = 16_000.0
    @ObservationIgnored private var loudest: Float = 0
    @ObservationIgnored private var fade: Task<Void, Never>?

    init(_ parts: TalkParts = TalkParts()) { self.parts = parts }

    /// Looks up which languages this iPhone can recognise on its own.
    func lookUp() async {
        guard hearable == nil else { return }
        var able: Set<TalkLanguage> = []
        for l in TalkLanguage.allCases where await parts.can(l) { able.insert(l) }
        hearable = able
    }

    private func changed(from old: TalkChoice) {
        problem = nil; canRetry = false; fade?.cancel()
        if old.audio != choice.audio { voice.stopSpeaking(at: .immediate); saying = nil }
        if choice.audio != nil, old.audio != choice.audio { loud() }
        if choice.subtitles == nil { subtitle = nil }
        guard choice.on else { stop(); return }
        if !old.on || old.spoken != choice.spoken || work == nil { start(again: old.spoken == choice.spoken); return }
        // Same speech, perhaps another language to put it in.
        let r = round
        if !choice.dubs(spoken) { lower(false) }
        enqueue { [weak self] in
            guard let self, r == self.round, let s = self.spoken else { return }
            do { try await self.openTargets(from: s) } catch { if r == self.round { self.fail(error) }; return }
            guard r == self.round else { return }
            self.settle()
            let t = self.now()
            for l in self.track.lines where l.end > t { await self.fill(l, s) }
        }
    }

    func retry() {
        guard canRetry else { return }
        problem = nil; canRetry = false; choice = last
    }
    func dismiss() { fade?.cancel(); problem = nil; canRetry = false }

    /// The video jumped to another moment.
    func jumped() {
        voice.stopSpeaking(at: .immediate); saying = nil
        guard choice.on, work != nil else { return }
        backdrop?.rest()
        if film != nil || page?.listeningToStream == true { start() } else { track.clear(); live = [] }
    }

    func stop() {
        round += 1; work?.cancel(); work = nil; queue?.cancel(); queue = nil
        voice.stopSpeaking(at: .immediate); saying = nil; track.clear(); subtitle = nil; status = nil; spoken = nil; missed = 0
        sessions.values.forEach { $0.cancel() }; sessions = [:]; via.values.forEach { $0.cancel() }; via = [:]; live = []; loudest = 0
        waiting?.resume(returning: false); waiting = nil; asking = nil
        if film == nil, page?.heard != nil || page?.cue != nil || listening { page?.send("hush") }
        page?.heard = nil; page?.cue = nil; listening = false; known = false
        page?.listeningToStream = false; page?.stream.clear(); backdrop?.stop(); backdrop = nil; allOrNothing = false; bare = 99
        lower(false)
    }
    @ObservationIgnored private var listening = false
    /// Whether the page already said which language is spoken.
    @ObservationIgnored private var known = false
    @ObservationIgnored private(set) var backdrop: Backdrop?
    /// Opens the page again so that a streamed video's sound can be heard. False if that was already done.
    @ObservationIgnored var reopen: (TalkChoice) -> Bool = { _ in false }

    private func start(again: Bool = true) {
        let keep = again ? spoken : nil
        stop(); spoken = choice.spoken ?? keep
        let r = round
        status = "Getting translation ready"
        work = Task { [weak self] in
            do { try await self?.run(r) } catch is CancellationError {} catch { if self?.round == r { self?.fail(error) } }
        }
    }
    /// Back to the original sound, with the reason shown.
    private func fail(_ e: Error) {
        let known = e as? Listener.Problem
        let why = known?.localizedDescription ?? "Translation couldn’t start. Check your connection for the one-time language download, then try again."
        last = choice
        stop()
        quiet = true; choice.audio = nil; choice.subtitles = nil; quiet = false
        problem = why; canRetry = known?.passes ?? true
        fade?.cancel()
        if !canRetry { fade = Task { [weak self] in try? await Task.sleep(for: .seconds(12)); if !Task.isCancelled { self?.problem = nil } } }
    }

    private func hear(_ x: [Float], _ rate: Double, _ l: TalkLanguage) async throws -> Listener.Heard {
        let f = parts.hear
        let job = Task.detached(priority: .userInitiated) { try await f(x, rate, l) }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    private func read(_ sound: SoundAhead, _ seconds: Double) async throws -> [Float] {
        // Waiting on a network read gets a queue of its own, so it never holds up Swift's threads.
        let x: [Float] = await withCheckedContinuation { c in Self.reading.async { c.resume(returning: sound.next(seconds)) } }
        if x.isEmpty, sound.broke { throw Listener.Problem.broken }
        return x
    }
    private static let reading = DispatchQueue(label: "browser.talk.sound", qos: .userInitiated)

    private func run(_ r: Int) async throws {
        func still() throws { if Task.isCancelled || r != round { throw CancellationError() } }
        // The page's own language is only a hint. Someone in India may well read a site in Hindi and watch English videos on it.
        let wanted = choice.audio ?? choice.subtitles
        let fallback = TalkLanguage.from(hint).flatMap { $0 == wanted ? nil : $0 } ?? wanted?.other ?? .english
        if let film {
            track.live = false
            let rate = SoundAhead.rate, from = now(), sound = try await SoundAhead(film(), from: from)
            defer { sound.stop() }
            var held = try await read(sound, 5)
            try still()
            // Nothing left to hear at the very end isn't a video without sound. Going back starts it again.
            guard !held.isEmpty else { if from > 1 { ready(); return }; throw Listener.Problem.silent }
            let s = try await language(held, rate: rate, fallback: fallback); try still()
            spoken = s; try await openTargets(from: s); try still()
            ready()
            var at = from, window = 6.0
            while !held.isEmpty {
                try still()
                while at - now() > 30 { try await Task.sleep(for: .milliseconds(300)); try still() }
                let c = held.count >= Int(3 * rate) ? TalkTrack.cut(held, rate: rate, after: Double(held.count) / rate * 0.55) : held.count
                let piece = Array(held[..<c]), left = Array(held[c...])
                let heard = try await hear(piece, rate, s)
                try still(); add(heard.words, offset: at, s)
                at += Double(c) / rate
                // Once ahead, longer stretches hear whole sentences.
                window = min(12, window + 2)
                let more = try await read(sound, window)
                try still()
                held = left + more
                if more.isEmpty {
                    if !left.isEmpty { let tail = try await hear(left, rate, s); try still(); add(tail.words, offset: at, s) }
                    return
                }
                // Fallen behind: skip on to just after the picture.
                let behind = now() + 1 - at
                if behind > 3 {
                    track.forget(before: now())
                    var skip = behind
                    let take = min(held.count, Int(skip * rate)); held.removeFirst(take); at += Double(take) / rate; skip -= Double(take) / rate
                    while skip > 0 {
                        let x = try await read(sound, min(skip, 10)); try still()
                        guard !x.isEmpty else { return }
                        at += Double(x.count) / rate; skip -= Double(x.count) / rate
                    }
                    held += try await read(sound, 5); try still()
                    window = 5
                }
            }
            return
        }
        guard let page else { throw Listener.Problem.unheard }
        track.live = true
        await page.settled(); try still()
        listening = true
        page.stream.clear(); page.listeningToStream = true
        page.heard = { [weak self] x, rate, _ in
            guard let self, r == self.round else { return }
            if rate != self.liveRate { self.live = [] }
            self.liveRate = rate; self.live.append(contentsOf: x)
            self.loudest = max(self.loudest, x.reduce(0) { max($0, abs($1)) })
            if self.live.count > Int(rate * 10) { self.live.removeFirst(self.live.count - Int(rate * 5)) }
        }
        var kind = await page.call("hear") as? String ?? ""
        try still()
        if kind == "stream" {
            page.heard = nil; track.live = false
            let sound = page.stream, back = Backdrop(sound); backdrop = back; allOrNothing = true
            let decoding = Task.detached(priority: .userInitiated) { [weak self] in
                while !Task.isCancelled {
                    guard let t = await self?.now(), let apart = await self?.voices(out: ()) else { return }
                    await sound.decode(around: t, apart: apart)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { decoding.cancel() }
            let told = TalkLanguage.from(await page.call("tongue") as? String); try still()
            known = told != nil
            try await streamed(sound, fallback: told ?? fallback, r)
            return
        }
        page.listeningToStream = false
        // iOS keeps a stream's sound from the app unless it was asked for before the page loaded.
        if await page.call("streams") as? Bool == true { try still(); if reopen(choice) { return } }
        try still()
        if kind == "pcm" {
            status = "Listening to the video"
            // Some sites hand out silence. Give it a moment while playing.
            var waited = 0
            while waited < 60, Double(live.count) < liveRate * 2.5 || loudest == 0 {
                try await Task.sleep(for: .milliseconds(100)); try still()
                if page.state?.playing == true { waited += 1 }
            }
            if loudest == 0 { page.heard = nil; live = []; kind = await page.call("words") as? String ?? "" }
        } else { page.heard = nil }
        try still()
        if kind == "cues" {
            track.live = false; allOrNothing = true
            let tag = await page.call("tongue") as? String; try still()
            let s = choice.spoken ?? TalkLanguage.from(tag) ?? fallback
            spoken = s; try await openTargets(from: s); try still(); ready()
            page.cue = { [weak self] a, b, text, _ in
                guard let self, r == self.round else { return }
                let clean = TalkTrack.plainCaption(text)
                guard !clean.isEmpty, b > self.now() else { return }
                self.line(TalkLine(start: a, end: max(b, a + 1), spoken: s, text: clean), s)
            }
            page.send("listen")
            while true { try await Task.sleep(for: .seconds(3600)) }
        }
        guard kind == "pcm" else { throw Listener.Problem.unheard }
        let sample = live, rate = liveRate
        let s = try await language(sample, rate: rate, fallback: fallback); try still()
        spoken = s; try await openTargets(from: s); try still(); ready()
        while true {
            try await Task.sleep(for: .milliseconds(100)); try still()
            let span = Double(live.count) / rate
            // Speak on a pause, or at about three seconds, whichever comes first.
            let tail = live.suffix(Int(rate * 0.3)), calm = !tail.isEmpty && tail.reduce(0) { max($0, abs($1)) } < max(0.02, loudest * 0.08)
            guard span >= 3.2 || (span >= 1.2 && calm) else { continue }
            let c = calm ? live.count : TalkTrack.cut(live, rate: rate, after: 1.8)
            let piece = Array(live[..<c]); live.removeFirst(c)
            if piece.allSatisfy({ abs($0) < 0.01 }) { continue }
            let heard = try await hear(piece, rate, s)
            try still(); add(heard.words, offset: 0, s)
        }
    }

    /// A streamed video's sound, heard as far ahead as the page has loaded it.
    private func streamed(_ sound: StreamSound, fallback: TalkLanguage, _ r: Int) async throws {
        func still() throws { if Task.isCancelled || r != round { throw CancellationError() } }
        let rate = SoundAhead.rate
        var waited = 0
        while sound.reach(from: now()) - now() < 2 {
            try await Task.sleep(for: .milliseconds(100)); try still()
            waited += 1; if waited > 80 { throw Listener.Problem.unheard }
        }
        let sample = sound.take(from: now(), seconds: min(8, sound.reach(from: now()) - now()))
        let s = try await language(sample, rate: rate, fallback: fallback); try still()
        spoken = s; try await openTargets(from: s); try still(); ready()
        var at = now(), length = page?.state?.length ?? 0
        while true {
            try still()
            // Another video on the same page, such as an advert ending.
            if let l = page?.state?.length, length > 0, l > 0, abs(l - length) > 1 { track.clear(); at = now(); sound.forgetDecoded() }
            length = page?.state?.length ?? length
            if at < now() - 2 { at = now() }
            let have = sound.reach(from: at) - at
            let short = at < now() + 2 ? 2.5 : 6.0
            guard have >= short, at - now() < 30 else { try await Task.sleep(for: .milliseconds(150)); continue }
            let window = sound.take(from: at, seconds: min(have, at < now() + 2 ? 5 : 10))
            guard window.count > Int(rate) else { try await Task.sleep(for: .milliseconds(150)); continue }
            let c = TalkTrack.cut(window, rate: rate, after: Double(window.count) / rate * 0.55)
            let piece = Array(window[..<max(1, c)])
            if piece.contains(where: { abs($0) > 0.01 }) {
                let heard = try await hear(piece, rate, s); try still(); add(heard.words, offset: at, s)
            }
            at += Double(piece.count) / rate
        }
    }

    /// What can be heard right now in place of the original.
    var sounds: (music: Bool, voice: Bool) { (backdrop?.sounding == true, voice.isSpeaking) }
    private func voices(out: Void) -> Bool { choice.audio != nil }
    private func ready() {
        status = nil
        if let a = choice.audio, a == spoken, choice.spoken == nil {
            problem = "This video already sounds like \(a.plain), so you hear it as it is. If that’s wrong, pick the Video language yourself."; canRetry = false; fade?.cancel()
            fade = Task { [weak self] in try? await Task.sleep(for: .seconds(12)); if !Task.isCancelled { self?.problem = nil } }
        }
        if film == nil, choice.dubs(spoken) { try? Backdrop.session() }
        settle()
    }
    /// Whether the page's sound can only be on or off, and how long nothing has stood in for it.
    @ObservationIgnored private var allOrNothing = false
    @ObservationIgnored private var bare = 99
    /// The original only gives way to something that can really be heard in its place, so there is never just silence.
    private func settle() {
        guard choice.dubs(spoken), status == nil else { lower(false); return }
        guard allOrNothing else { lower(true); return }
        bare = backdrop?.sounding == true || voice.isSpeaking ? 0 : bare + 1
        lower(bare < 6)
    }

    /// The chosen language, or the one it hears spoken.
    private func language(_ x: [Float], rate: Double, fallback: TalkLanguage) async throws -> TalkLanguage {
        if let s = spoken { try await prepare(s); return s }
        await lookUp()
        let able = TalkLanguage.allCases.filter { hearable?.contains($0) == true }
        guard !able.isEmpty else { throw Listener.Problem.unsupported(fallback) }
        let guess = able.contains(fallback) ? fallback : able.contains(.english) ? .english : able[0]
        try await prepare(guess)
        guard able.count > 1, !known else { return guess }
        let first = try await hear(x, rate, guess)
        var heard: [TalkLanguage: (words: Int, sure: Double)] = [guess: (Self.size(first), first.sure)]
        // Other languages are only fetched when the first guess hears little.
        let weak = first.sure < 0.7 || Self.size(first) < 4
        var others: [TalkLanguage] = []
        for l in able where l != guess {
            let installed = await parts.installed(l)
            // Chinese and Japanese aren't downloaded on a hunch: they are used when already here, or picked by hand.
            guard weak ? installed || l == guess.other : installed && l == guess.other else { continue }
            if (try? await prepare(l)) != nil { others.append(l) }
        }
        try Task.checkCancellation()
        status = "Finding the language spoken"
        let f = parts.hear
        await withTaskGroup(of: (TalkLanguage, Listener.Heard?).self) { g in
            for l in others { g.addTask { (l, try? await f(x, rate, l)) } }
            for await (l, h) in g { if let h { heard[l] = (Self.size(h), h.sure) } }
        }
        return TalkTrack.likelier(heard, fallback: guess, asked: choice.audio)
    }
    private static func size(_ h: Listener.Heard) -> Int {
        let t = h.words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let wide = t.unicodeScalars.filter { $0.value >= 0x3000 && $0.value <= 0x9fff }.count
        return t.split(separator: " ").count + wide / 2
    }
    private func prepare(_ l: TalkLanguage) async throws {
        guard await parts.can(l) else { throw Listener.Problem.unsupported(l) }
        if await !parts.installed(l) { status = "Downloading \(l.plain) speech, once" }
        try await parts.prepare(l)
    }

    private func openTargets(from s: TalkLanguage) async throws {
        let r = round
        for l in TalkLanguage.allCases where choice.targets.contains(l) && l != s {
            if l == choice.audio, !parts.hasVoice(l) { throw Listener.Problem.noVoice(l) }
            if sessions[l] != nil || parts.translate != nil { continue }
            // Where a pair isn't offered directly, the way goes through English.
            if await Self.state(s, l) == .unsupported, s != .english, l != .english {
                let one = try await session(s, .english, r), two = try await session(.english, l, r)
                sessions[l] = one; via[l] = two
            } else {
                sessions[l] = try await session(s, l, r)
            }
            status = nil
        }
    }
    private static func state(_ s: TalkLanguage, _ l: TalkLanguage) async -> LanguageAvailability.Status {
        let a: LanguageAvailability = if #available(iOS 26.4, *) { LanguageAvailability(preferredStrategy: .lowLatency) } else { LanguageAvailability() }
        return await a.status(from: s.language, to: l.language)
    }
    private func session(_ s: TalkLanguage, _ l: TalkLanguage, _ r: Int) async throws -> TranslationSession {
        let state = await Self.state(s, l)
        guard r == round else { throw CancellationError() }
        switch state {
        case .installed: break
        case .supported:
            status = "Getting \(l.plain) translation"
            let ok = await download(s, l)
            guard r == round else { throw CancellationError() }
            guard ok else { throw Listener.Problem.noTranslation(l) }
        default: throw Listener.Problem.noTranslation(l)
        }
        let t: TranslationSession = if #available(iOS 26.4, *) { TranslationSession(installedSource: s.language, target: l.language, preferredStrategy: .lowLatency) } else { TranslationSession(installedSource: s.language, target: l.language) }
        try? await t.prepareTranslation()
        guard r == round else { t.cancel(); throw CancellationError() }
        return t
    }
    private func download(_ s: TalkLanguage, _ l: TalkLanguage) async -> Bool {
        waiting?.resume(returning: false); waiting = nil
        return await withCheckedContinuation { c in
            waiting = c
            asking = if #available(iOS 26.4, *) { TranslationSession.Configuration(source: s.language, target: l.language, preferredStrategy: .lowLatency) } else { TranslationSession.Configuration(source: s.language, target: l.language) }
        }
    }
    func downloaded(_ ok: Bool) { waiting?.resume(returning: ok); waiting = nil; asking = nil }

    private func translate(_ text: String, into l: TalkLanguage) async -> String? {
        if let f = parts.translate { return try? await f(text, l) }
        guard let one = try? await sessions[l]?.translate(text).targetText else { return nil }
        guard let two = via[l] else { return one }
        return try? await two.translate(one).targetText
    }
    private func add(_ words: Listener.Words, offset: Double, _ s: TalkLanguage) {
        for p in TalkTrack.phrases(words) { line(TalkLine(start: p.start + offset, end: p.end + offset, spoken: s, text: p.text), s) }
    }
    private func line(_ l: TalkLine, _ s: TalkLanguage) {
        let r = round
        enqueue { [weak self] in
            guard let self, r == self.round else { return }
            // Already past by the time its turn comes.
            if !self.track.live, l.end < self.now() { return }
            var l = l
            for t in self.choice.targets where t != s {
                if let x = await self.translate(l.text, into: t) { l.into[t] = x; self.missed = 0 } else { self.missed += 1 }
            }
            guard r == self.round else { return }
            if self.missed >= 5 { self.fail(Listener.Problem.broken); return }
            self.track.add(l, now: self.now())
        }
    }
    private func fill(_ l: TalkLine, _ s: TalkLanguage) async {
        let r = round
        for t in choice.targets where t != s && l.into[t] == nil {
            if let x = await translate(l.text, into: t), r == round { track.update(l.id, t, x) }
        }
    }
    /// One translation at a time, in the order spoken.
    private func enqueue(_ job: @escaping @MainActor () async -> Void) {
        let before = queue
        queue = Task { await before?.value; if !Task.isCancelled { await job() } }
    }

    /// Ten times a second from the player.
    func tick(_ t: Double, playing: Bool, rate: Double) {
        guard choice.on, work != nil else { return }
        let sub = choice.subtitles.flatMap { track.subtitle(at: t, in: $0) }
        if sub != subtitle { subtitle = sub }
        if let b = backdrop { b.tick(page?.place ?? t, playing: playing && choice.dubs(spoken) && status == nil, rate: rate, hush: hush) }
        if playing, allOrNothing { settle() }
        guard playing else { if voice.isSpeaking { voice.stopSpeaking(at: .immediate); saying = nil }; return }
        guard choice.dubs(spoken), let a = choice.audio, !hush else { return }
        // The line before is given its own time to finish; past that the voice moves on.
        if voice.isSpeaking, let p = saying, t < p.end + 0.4 { return }
        guard let l = track.due(at: t, in: a), let text = l.text(in: a) else { return }
        if voice.isSpeaking { voice.stopSpeaking(at: .word) }
        let u = AVSpeechUtterance(string: text)
        if voices[a] == nil { voices[a] = Self.bestVoice(a) }
        u.voice = voices[a]
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate, TalkTrack.pace(text, within: (l.end - max(l.start, t)) / max(rate, 0.5), base: AVSpeechUtteranceDefaultSpeechRate))
        u.preUtteranceDelay = 0; u.postUtteranceDelay = 0
        saying = l; voice.speak(u)
    }

    /// The best sounding voice the person has on this iPhone for a language.
    static func bestVoice(_ l: TalkLanguage) -> AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(l.rawValue) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
        let near = all.filter { $0.language == l.voice }
        return (near.isEmpty ? all : near).max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: l.voice)
    }
}
