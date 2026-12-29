import AVFoundation
import Foundation
import Translation

/// Spoken audio and subtitles in another language, for the browser's player.
/// Everything is worked out on this phone and forgotten when the player closes.
@MainActor @Observable final class BrowserTalk {
    var choice = TalkChoice() { didSet { if choice != oldValue { changed(from: oldValue) } } }
    private(set) var spoken: TalkLanguage?
    private(set) var subtitle: String?
    private(set) var status: String?
    /// Asks iOS for a translation language that isn't on the phone yet.
    var asking: TranslationSession.Configuration?

    @ObservationIgnored var now: () -> Double = { 0 }
    @ObservationIgnored var lower: (Bool) -> Void = { _ in }
    @ObservationIgnored var film: (() -> AVAsset)?
    @ObservationIgnored weak var page: PageVideo?
    @ObservationIgnored var hint = ""
    @ObservationIgnored var hush = false { didSet { if hush { voice.stopSpeaking(at: .immediate) } } }

    @ObservationIgnored private var track = TalkTrack()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var sessions: [TalkLanguage: TranslationSession] = [:]
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var live: [Float] = []
    @ObservationIgnored private var liveAt = 0.0
    @ObservationIgnored private var liveRate = 16_000.0
    @ObservationIgnored private var loudest: Float = 0

    private func changed(from old: TalkChoice) {
        if old.audio != choice.audio { voice.stopSpeaking(at: .immediate) }
        if choice.subtitles == nil { subtitle = nil }
        guard choice.on else { stop(); return }
        if !old.on || old.spoken != choice.spoken || work == nil { start(again: old.spoken == choice.spoken); return }
        // Same speech, perhaps another language to put it in.
        let r = round
        lower(choice.dubs(spoken))
        enqueue { [weak self] in
            guard let self, r == self.round, let s = self.spoken else { return }
            do { try await self.openTargets(from: s) } catch { if r == self.round { self.fail(error) }; return }
            guard r == self.round else { return }
            self.lower(self.choice.dubs(s))
            let t = self.now()
            for l in self.track.lines where l.end > t { await self.fill(l, s) }
        }
    }

    /// The video jumped to another moment.
    func jumped() {
        voice.stopSpeaking(at: .immediate)
        guard choice.on else { return }
        if track.live { track.clear(); live = []; return }
        if film != nil { start() }
    }

    func stop() {
        round += 1; work?.cancel(); work = nil; queue?.cancel(); queue = nil
        voice.stopSpeaking(at: .immediate); track.clear(); subtitle = nil; status = nil; spoken = nil
        sessions.values.forEach { $0.cancel() }; sessions = [:]; live = []; loudest = 0
        waiting?.resume(returning: false); waiting = nil; asking = nil
        page?.heard = nil; page?.cue = nil; if film == nil { page?.send("hush") }
        lower(false)
    }

    private func start(again: Bool = true) {
        let keep = again ? spoken : nil
        stop(); spoken = choice.spoken ?? keep
        let r = round
        status = "Getting translation ready"
        work = Task { [weak self] in
            do { try await self?.run(r) } catch is CancellationError {} catch { if self?.round == r { self?.fail(error) } }
        }
    }
    private func fail(_ e: Error) {
        let why = e is Listener.Problem ? e.localizedDescription : "Translation couldn’t start. Check your connection for the one-time language download and try again."
        stop(); status = why
    }

    private func run(_ r: Int) async throws {
        func still() throws { if Task.isCancelled || r != round { throw CancellationError() } }
        let fallback = TalkLanguage.from(hint) ?? choice.targets.first?.other ?? .english
        if let film {
            track.live = false
            let from = now(), sound = try await SoundAhead(film(), from: from)
            defer { sound.stop() }
            var held = await Task.detached { sound.next(6) }.value
            try still(); guard !held.isEmpty else { throw Listener.Problem.silent }
            let s = try await language(held, rate: SoundAhead.rate, fallback: fallback); try still()
            spoken = s; try await openTargets(from: s); try still()
            ready()
            var at = from
            while !held.isEmpty {
                try still()
                while at - now() > 25 { try await Task.sleep(for: .milliseconds(300)) }
                let c = held.count >= Int(4 * SoundAhead.rate) ? TalkTrack.cut(held, rate: SoundAhead.rate, after: Double(held.count) / SoundAhead.rate * 0.6) : held.count
                let piece = Array(held[..<c]), left = Array(held[c...])
                let heard = try await Task.detached { try await Listener.hear(piece, rate: SoundAhead.rate, in: s) }.value
                try still(); add(heard.words, offset: at, s)
                at += Double(c) / SoundAhead.rate
                held = left + (await Task.detached { sound.next(7) }.value)
                if held.count == left.count, !left.isEmpty {
                    let tail = try await Task.detached { try await Listener.hear(left, rate: SoundAhead.rate, in: s) }.value
                    try still(); add(tail.words, offset: at, s); return
                }
                // Fallen behind: catch up with the picture.
                if at < now() - 3, work != nil { start(); return }
            }
            return
        }
        guard let page else { throw Listener.Problem.unheard }
        track.live = true
        var kind = await page.call("hear") as? String ?? ""
        try still()
        if kind == "pcm" {
            track.live = true
            page.heard = { [weak self] x, rate, t in
                guard let self, r == self.round else { return }
                if self.live.isEmpty { self.liveAt = t }
                self.liveRate = rate; self.live.append(contentsOf: x)
                self.loudest = max(self.loudest, x.reduce(0) { max($0, abs($1)) })
                if self.live.count > Int(rate * 12) { self.live.removeFirst(self.live.count - Int(rate * 6)) }
            }
            // Some sites hand out silence. Give it a moment while playing.
            var waited = 0
            while waited < 60, Double(live.count) < liveRate * 2.5 || loudest == 0 {
                try await Task.sleep(for: .milliseconds(100)); try still()
                if page.state?.playing == true { waited += 1 }
            }
            try still()
            if loudest == 0 { page.heard = nil; live = []; kind = await page.call("words") as? String ?? "" }
        }
        try still()
        if kind == "cues" {
            track.live = false
            let s = choice.spoken ?? fallback
            spoken = s; try await openTargets(from: s); try still(); ready()
            page.cue = { [weak self] a, b, text, tag in
                guard let self, r == self.round else { return }
                let clean = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                guard !clean.isEmpty else { return }
                if let t = TalkLanguage.from(tag), t != s, self.choice.spoken == nil { self.hint = tag; self.spoken = t; self.start(); return }
                self.line(TalkLine(start: a, end: max(b, a + 1), spoken: s, text: clean), s)
            }
            while true { try await Task.sleep(for: .seconds(3600)) }
        }
        guard kind == "pcm" else { throw Listener.Problem.unheard }
        let sample = live, rate = liveRate
        let s = try await language(sample, rate: rate, fallback: fallback); try still()
        spoken = s; try await openTargets(from: s); try still(); ready()
        while true {
            try await Task.sleep(for: .milliseconds(150)); try still()
            let span = Double(live.count) / rate
            // Speak on a pause, or at about three seconds, whichever comes first.
            let tail = live.suffix(Int(rate * 0.3)), quiet = !tail.isEmpty && tail.reduce(0) { max($0, abs($1)) } < 0.03
            guard span >= 3.2 || (span >= 1.2 && quiet) else { continue }
            let c = quiet ? live.count : TalkTrack.cut(live, rate: rate, after: 1.8)
            let piece = Array(live[..<c]); live.removeFirst(c)
            let heard = try await Task.detached { try await Listener.hear(piece, rate: rate, in: s) }.value
            try still(); add(heard.words, offset: 0, s)
        }
    }

    private func ready() { status = nil; lower(choice.dubs(spoken)) }

    /// The chosen language, or the one it hears spoken.
    private func language(_ x: [Float], rate: Double, fallback: TalkLanguage) async throws -> TalkLanguage {
        if let s = spoken { try await prepare(s); return s }
        var able: [TalkLanguage] = []
        for l in TalkLanguage.allCases where await Listener.can(l) { able.append(l) }
        guard !able.isEmpty else { throw Listener.Problem.unsupported(fallback) }
        var guess = able.contains(fallback) ? fallback : able[0]
        try await prepare(guess)
        // The other language is only downloaded when the first guess hears little.
        if able.count > 1 {
            let other = guess.other
            let first = try await Task.detached { [guess] in try await Listener.hear(x, rate: rate, in: guess) }.value
            let count = first.words.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.count
            let installed = await Listener.installed(other)
            if installed || first.sure < 0.6 || count < 3 {
                if (try? await prepare(other)) != nil { guess = await Listener.guess(x, rate: rate, among: able, fallback: guess) }
            }
        }
        return guess
    }
    private func prepare(_ l: TalkLanguage) async throws {
        if await !Listener.installed(l) { status = "Downloading \(l.plain) speech, once" }
        try await Listener.prepare(l)
    }

    private func openTargets(from s: TalkLanguage) async throws {
        for l in choice.targets where l != s {
            if l == choice.audio, AVSpeechSynthesisVoice(language: l.voice) == nil { throw Listener.Problem.noVoice(l) }
            if sessions[l] != nil { continue }
            let a: LanguageAvailability = if #available(iOS 26.4, *) { LanguageAvailability(preferredStrategy: .lowLatency) } else { LanguageAvailability() }
            switch await a.status(from: s.language, to: l.language) {
            case .installed: break
            case .supported:
                status = "Getting \(l.plain) translation"
                guard await download(s, l) else { throw Listener.Problem.noTranslation(l) }
            default: throw Listener.Problem.noTranslation(l)
            }
            let t: TranslationSession = if #available(iOS 26.4, *) { TranslationSession(installedSource: s.language, target: l.language, preferredStrategy: .lowLatency) } else { TranslationSession(installedSource: s.language, target: l.language) }
            try? await t.prepareTranslation()
            sessions[l] = t; status = nil
        }
    }
    private func download(_ s: TalkLanguage, _ l: TalkLanguage) async -> Bool {
        waiting?.resume(returning: false); waiting = nil
        return await withCheckedContinuation { c in
            waiting = c
            asking = if #available(iOS 26.4, *) { TranslationSession.Configuration(source: s.language, target: l.language, preferredStrategy: .lowLatency) } else { TranslationSession.Configuration(source: s.language, target: l.language) }
        }
    }
    func downloaded(_ ok: Bool) { waiting?.resume(returning: ok); waiting = nil; asking = nil }

    private func add(_ words: Listener.Words, offset: Double, _ s: TalkLanguage) {
        for p in TalkTrack.phrases(words) { line(TalkLine(start: p.start + offset, end: p.end + offset, spoken: s, text: p.text), s) }
    }
    private func line(_ l: TalkLine, _ s: TalkLanguage) {
        let r = round
        enqueue { [weak self] in
            guard let self, r == self.round else { return }
            var l = l
            for t in self.choice.targets where t != s { if let x = try? await self.sessions[t]?.translate(l.text).targetText { l.into[t] = x } }
            guard r == self.round else { return }
            self.track.add(l, now: self.now())
        }
    }
    private func fill(_ l: TalkLine, _ s: TalkLanguage) async {
        let r = round
        for t in choice.targets where t != s && l.into[t] == nil {
            if let x = try? await sessions[t]?.translate(l.text).targetText, r == round { track.update(l.id, t, x) }
        }
    }
    /// One translation at a time, in the order spoken.
    private func enqueue(_ job: @escaping @MainActor () async -> Void) {
        let before = queue
        queue = Task { await before?.value; if !Task.isCancelled { await job() } }
    }

    /// Ten times a second from the player.
    func tick(_ t: Double, playing: Bool, rate: Double) {
        guard choice.on else { return }
        let sub = choice.subtitles.flatMap { track.subtitle(at: t, in: $0) }
        if sub != subtitle { subtitle = sub }
        guard playing else { if voice.isSpeaking { voice.stopSpeaking(at: .immediate) }; return }
        guard choice.dubs(spoken), let a = choice.audio, let l = track.due(at: t, in: a), let text = l.text(in: a), !hush else { return }
        // A late line gives way to the one being said now.
        if voice.isSpeaking { voice.stopSpeaking(at: .word) }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: a.voice)
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate, TalkTrack.pace(text, within: (l.end - l.start) / max(rate, 0.5), base: AVSpeechUtteranceDefaultSpeechRate))
        u.preUtteranceDelay = 0; u.postUtteranceDelay = 0
        voice.speak(u)
    }
}
