#if DEBUG
import AVFoundation
import UIKit

/// Used by the UI tests only and compiled out of release builds. Keeps test vaults away from a real one.
@MainActor enum TestSupport {
    private static var args: [String] { ProcessInfo.processInfo.arguments }
    /// Lets the tests take pictures of screens that otherwise come out empty.
    nonisolated static let showsAll = ProcessInfo.processInfo.arguments.contains("-showall")
    /// For the website films: a Guide page plays only its demo, filling the whole screen. The website shows the words beside it.
    nonisolated static let filmDemo = ProcessInfo.processInfo.arguments.contains("-filmdemo")
    static let wantsBrowserFilm = ProcessInfo.processInfo.arguments.contains("-browserfilm")
    static var browserFilm: URL?
    /// Keeps the test video in the page, as streams are.
    static var browserInPage: Bool { args.contains("-browserpage") }
    static var liveSite: String? { args.first { $0.hasPrefix("-livesite=") }.map { String($0.dropFirst(10)) } }
    /// Stands in for speech and translation, which the simulator doesn't have. "-talkfails" makes it fail.
    static var browserTalk: TalkParts {
        var t = TalkParts()
        t.can = { _ in true }; t.installed = { _ in true }; t.prepare = { _ in }; t.hasVoice = { _ in true }
        t.hear = { x, r, l in Listener.Heard(words: l == .english ? [(text: "Welcome to Foldlatch.", at: 0.2, length: min(3, Double(x.count) / r))] : [], sure: 0.9) }
        let fails = args.contains("-talkfails")
        t.translate = { _, l in if fails { throw URLError(.notConnectedToInternet) }; return l == .hindi ? "फोल्डलैच में आपका स्वागत है।" : "Welcome to Foldlatch." }
        if fails { t.prepare = { _ in throw URLError(.notConnectedToInternet) } }
        return t
    }
    /// A page with one video on it, for the player's walkthrough.
    static func browserPage() async -> String? {
        guard let u = try? await film(320, 180, seconds: 40), let d = try? Data(contentsOf: u) else { return nil }
        browserFilm = u
        if args.contains("-filmpage") { return "<meta name=viewport content='width=device-width'><title>Tide</title><style>body{margin:0;font:17px/1.5 -apple-system;color:#1c2b33;background:#fff}@media(prefers-color-scheme:dark){body{color:#e9eef0;background:#14191c}}main{padding:20px}h1{font-size:30px;line-height:1.15;margin:18px 0 8px}video{width:100%;border-radius:14px;display:block}button{font:600 17px -apple-system;color:#fff;background:#23707a;border:0;border-radius:12px;padding:13px 20px}</style><main><video id=v playsinline src='data:video/quicktime;base64,\(d.base64EncodedString())'></video><h1>The turning tide</h1><p>A short film about one bay, from first light to the evening boats.</p><button onclick='v.play()'>Play the film</button></main>" }
        return "<meta name=viewport content='width=device-width'><title>Film</title><body style='background:#eee'><header style='position:fixed;top:0;left:0;right:0;height:40px;background:red;z-index:9999'>Site header</header><main style='margin-top:60px;transform:translateZ(0);overflow:hidden'><video id=v playsinline controls style='width:100%' src='data:video/quicktime;base64,\(d.base64EncodedString())'></video></main><button id=go style='font-size:28px' onclick='v.play()'>Start film</button></body>"
    }
    static func model() -> AppModel? {
        guard args.contains("-uitest") else { return nil }
        let root = URL.applicationSupportDirectory.appending(path: "FoldlatchUITest")
        if args.contains("-reset") {
            try? FileManager.default.removeItem(at: root); Keychain.delete(Lockout.account)
            for k in ["lockDelay", "faceDown", "breakIn", "biometrics", "calculator", "cover", "coverNotes", "appearance", "island", "attemptsSeen", "eraseAfter"] { UserDefaults.standard.removeObject(forKey: k) }
        }
        return AppModel(KeyManager(root: root))
    }
    /// Puts a few things in Plus, for someone who installed today.
    static func plan() { if args.contains("-plus") { var p = Plan(); p.live = true; p.seq = 1; p.freeItems = 250; for k in [Perk.clip, .autoBackup, .spaceSaver, .items] { p.perks[k.rawValue] = .init(plan: "plus", from: "2026-01-01", keep: true) }; Plus.shared.use(p, joined: .now) } }
    /// The two halves of a real Live Photo: a still and a film that carry the same identifier.
    static func livePhoto() async throws -> (still: URL, film: URL) {
        let id = UUID().uuidString, dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), a = dir.appending(path: "IMG_0042.jpg"), b = dir.appending(path: "IMG_0042.mov"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let g = UIGraphicsImageRenderer(size: .init(width: 360, height: 640), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in UIColor.systemTeal.setFill(); c.fill(.init(x: 0, y: 0, width: 360, height: 640)); UIColor.white.setFill(); c.cgContext.fillEllipse(in: .init(x: 110, y: 120, width: 80, height: 80)) }
        let d = CGImageDestinationCreateWithURL(a as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, g.cgImage!, [kCGImagePropertyMakerAppleDictionary: ["17": id]] as CFDictionary); guard CGImageDestinationFinalize(d) else { throw VaultError.unsupported }
        let source = try await film(); defer { try? FileManager.default.removeItem(at: source) }; let asset = AVURLAsset(url: source), wr = try AVAssetWriter(outputURL: b, fileType: .mov), rd = try AVAssetReader(asset: asset)
        func item(_ k: AVMetadataIdentifier, _ v: any NSCopying & NSObjectProtocol, _ t: CFString) -> AVMetadataItem { let m = AVMutableMetadataItem(); m.identifier = k; m.value = v; m.dataType = t as String; return m }
        wr.metadata = [item(.quickTimeMetadataContentIdentifier, id as NSString, kCMMetadataBaseDataType_UTF8)]
        var pipes: [(AVAssetWriterInput, AVAssetReaderTrackOutput)] = []
        for t in try await asset.load(.tracks) { let o = AVAssetReaderTrackOutput(track: t, outputSettings: nil), i = AVAssetWriterInput(mediaType: t.mediaType, outputSettings: nil, sourceFormatHint: try await t.load(.formatDescriptions).first); rd.add(o); wr.add(i); pipes.append((i, o)) }
        let still = AVMetadataIdentifier("mdta/com.apple.quicktime.still-image-time"); var f: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [[kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier: still.rawValue, kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType: kCMMetadataBaseDataType_SInt8]] as CFArray, formatDescriptionOut: &f)
        let mi = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: f), ma = AVAssetWriterInputMetadataAdaptor(assetWriterInput: mi); wr.add(mi)
        rd.startReading(); wr.startWriting(); wr.startSession(atSourceTime: .zero); ma.append(.init(items: [item(still, 0 as NSNumber, kCMMetadataBaseDataType_SInt8)], timeRange: .init(start: .init(value: 1, timescale: 1), duration: .init(value: 1, timescale: 100)))); mi.markAsFinished()
        var open = pipes; while !open.isEmpty { for (n, p) in open.enumerated().reversed() where p.0.isReadyForMoreMediaData { if let s = p.1.copyNextSampleBuffer() { p.0.append(s) } else { p.0.markAsFinished(); open.remove(at: n) } }; try await Task.sleep(for: .milliseconds(1)) }
        await wr.finishWriting(); guard wr.status == .completed else { throw wr.error ?? VaultError.damaged }; return (a, b)
    }
    /// Three seconds of moving waves with a soft tone, and a place written into the file.
    static func film(_ w: Int = 360, _ h: Int = 640, seconds: Int = 3) async throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov"), wr = try AVAssetWriter(outputURL: u, fileType: .mov), m = AVMutableMetadataItem(); m.identifier = .quickTimeMetadataLocationISO6709; m.value = "+38.7223-009.1393/" as NSString; m.dataType = kCMMetadataBaseDataType_UTF8 as String; wr.metadata = [m]
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h]), p = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        let s = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1]); wr.add(v); wr.add(s); wr.startWriting(); wr.startSession(atSourceTime: .zero)
        let count = AVAudioFrameCount(44100 * seconds), f = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!, a = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: count)!; a.frameLength = count; for i in 0..<Int(count) { a.floatChannelData![0][i] = sinf(Float(i) * 0.06) * 0.3 }
        var c: CMSampleBuffer?, t = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44100), presentationTimeStamp: .zero, decodeTimeStamp: .invalid); CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: f.formatDescription, sampleCount: CMItemCount(count), sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &c); CMSampleBufferSetDataBufferFromAudioBufferList(c!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: a.audioBufferList); s.append(c!); s.markAsFinished()
        for n in 0..<(15 * seconds) {
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }; var b: CVPixelBuffer?; CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &b); CVPixelBufferLockBaseAddress(b!, []); let k = Double(n) / 15
            if let g = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                g.setFillColor(UIColor(hue: 0.5, saturation: 0.35, brightness: 0.95, alpha: 1).cgColor); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.setFillColor(UIColor.white.cgColor); g.fillEllipse(in: CGRect(x: Double(w) * (0.1 + 0.2 * k), y: Double(h) * 0.7, width: Double(w) * 0.2, height: Double(w) * 0.2))
                for z in 0..<3 { g.setFillColor(UIColor(hue: 0.55, saturation: 0.7, brightness: 0.75 - Double(z) * 0.2, alpha: 1).cgColor); g.move(to: .zero); for x in stride(from: 0, through: w, by: 8) { g.addLine(to: CGPoint(x: Double(x), y: Double(h) * (0.45 - Double(z) * 0.12) + 14 * sin(Double(x) / 40 + k * 3 + Double(z)))) }; g.addLine(to: CGPoint(x: w, y: 0)); g.fillPath() }
            }
            CVPixelBufferUnlockBaseAddress(b!, []); p.append(b!, withPresentationTime: CMTime(value: Int64(n), timescale: 15))
        }
        v.markAsFinished(); wr.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1)); await wr.finishWriting(); guard wr.status == .completed else { throw VaultError.unsupported }; return u
    }
    /// Six seconds of a soft tone, as the recorder would save it.
    static func voice() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a"), rate = 44100.0
        let file = try AVAudioFile(forWriting: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 6)), let out = b.floatChannelData?[0] else { throw VaultError.unsupported }
        b.frameLength = b.frameCapacity; for k in 0..<Int(b.frameLength) { let t = Double(k) / rate; out[k] = Float(0.15 * sin(2 * .pi * 220 * t) * abs(sin(t * 3))) }
        try file.write(from: b); return u
    }
    /// The simulator opens the real camera but has no lens, so its viewfinder is grey and its shutter does nothing. With "-lens" one of the
    /// simulator's own sample photos is put behind the camera's real controls, and the shutter hands that photo on just as the camera would.
    static func aim(_ c: UIImagePickerController) {
        guard args.contains("-lens"), let media = ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"], let all = UIImage(contentsOfFile: media + "/Media/DCIM/100APPLE/IMG_0005.JPG") else { return }
        let size = CGSize(width: 1500, height: 2000), k = max(size.width / all.size.width, size.height / all.size.height), f = UIGraphicsImageRendererFormat(); f.scale = 1
        let scene = UIGraphicsImageRenderer(size: size, format: f).image { _ in all.draw(in: .init(x: (size.width - all.size.width * k) * 0.62, y: (size.height - all.size.height * k) / 2, width: all.size.width * k, height: all.size.height * k)) }
        Task { [weak c] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(100)); guard let c else { return }
                guard let finder = Self.finder(in: c.view), let home = finder.superview else { continue }
                let box = UIView(frame: finder.frame), view = UIImageView(image: scene); box.clipsToBounds = true; box.isUserInteractionEnabled = false; box.backgroundColor = .black; view.frame = box.bounds.insetBy(dx: -14, dy: -18); view.contentMode = .scaleAspectFill; box.addSubview(view); home.addSubview(box)
                let press = Shutter(c, box, scene), tap = UITapGestureRecognizer(target: press, action: #selector(Shutter.tapped)); tap.cancelsTouchesInView = false; tap.delegate = press; c.view.addGestureRecognizer(tap); objc_setAssociatedObject(c, Unmanaged.passUnretained(c).toOpaque(), press, .OBJC_ASSOCIATION_RETAIN)
                // A hand is never quite still. Moved by hand too, since a test waits for animations to end.
                var t = 0.0; while !press.used, home.window != nil || t < 1 { t += 1 / 60; view.transform = .init(translationX: 7 * sin(t * 1.1), y: 8 * sin(t * 0.8 + 1)); try? await Task.sleep(for: .milliseconds(16)) }
                return
            }
        }
    }
    /// The camera's picture area: as wide as the screen and four thirds as high.
    private static func finder(in v: UIView) -> UIView? {
        if v.frame.minY > 40, v.frame.width > 300, abs(v.frame.height - v.frame.width * 4 / 3) < 3 { return v }
        for x in v.subviews { if let f = finder(in: x) { return f } }
        return nil
    }
    private final class Shutter: NSObject, UIGestureRecognizerDelegate {
        weak var camera: UIImagePickerController?; let box: UIView, scene: UIImage; var used = false
        init(_ c: UIImagePickerController, _ b: UIView, _ s: UIImage) { camera = c; box = b; scene = s }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let c = camera, !used else { return }
            let p = g.location(in: c.view), low = box.convert(box.bounds, to: c.view).maxY; guard abs(p.x - c.view.bounds.midX) < 45, p.y > low + 10, p.y < low + 105 else { return }
            used = true; box.alpha = 0; UIView.animate(withDuration: 0.25, delay: 0.08) { self.box.alpha = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { c.delegate?.imagePickerController?(c, didFinishPickingMediaWithInfo: [.originalImage: self.scene]) }
        }
    }
    /// Stands in for the public list of breached sites, so the walkthrough and the film need no internet.
    static var breachList: LeakCheck.Fetch? {
        guard args.contains("-uitest"), args.contains("-breached") else { return nil }
        let day = Date.now.addingTimeInterval(-30 * 86_400).ISO8601Format()
        return { _ in (Data(#"[{"Title":"Forum","Domain":"forum.example","AddedDate":"\#(day)","IsVerified":true,"DataClasses":["Passwords"]}]"#.utf8), 200) }
    }
    static func seed(_ store: VaultStore) {
        guard args.contains("-seed"), store.session.isPrimary, store.index.items.isEmpty else { return }
        Task {
            if args.contains("-shared") {
                let u = URL.cachesDirectory.appending(path: "SharedTest"); try? FileManager.default.removeItem(at: u); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
                if let c = try? Identity().card(name: "Ben") {
                    try? store.update { $0.contacts = [c]; $0.displayName = "Ana" }
                    if let id = try? await store.createShared("Family", in: u) { try? await store.setMembers(id, [.init(card: c, role: .editor)]); var r = PrivateRecord.blank(.wifi); r.title = "Home Wi-Fi"; r.set("Network", "Fold"); r.set("Password", "paper-crane-lantern"); r.vault = id; try? store.save(r); try? await store.sync(id) }
                }
                if !args.contains("-sharedmore") { return } // films want the shared vault and the photos together
            }
            if args.contains("-breached") { // a login whose site was breached after its password last changed
                var r = PrivateRecord.blank(.login); r.title = "forum.example"; r.set("Website", "forum.example"); r.set("Username", "ana"); r.set("Password", "paper-crane-lantern-42"); r.passwordChanged = .now.addingTimeInterval(-400 * 86_400); try? store.save(r)
            }
            if args.contains("-passkeys") { // two sites with passkeys, for the walkthrough and the film
                for (site, user) in [("shop.example", "ana@example.org"), ("bank.example", "ana.silva")] {
                    var r = PrivateRecord.blank(.login); r.title = site; r.set("Website", "https://" + site); r.set("Username", user); r.passkeys = [Passkey(site: site, user: user, handle: Data(user.utf8))]; try? store.save(r)
                }
            }
            if args.contains("-lived") { // a vault that has been in use for a while, for the films
                var log: [VaultEvent] = []; let day = 86_400.0
                for (ago, kind, detail) in [(6.1, .shared, "1 item"), (5.2, .exported, "2 files"), (3.4, .stopped, ""), (2.3, .deleted, "3 items"), (1.2, .shared, "2 items"), (1.1, .pinChanged, ""), (0.02, .screenshot, "")] as [(Double, VaultEvent.Kind, String)] { log = VaultEvent.adding(kind, detail, to: log, at: .now.addingTimeInterval(-ago * day)) }
                try? store.update { $0.activity = log; $0.people = [KnownPerson(name: "Mum", secret: .random(32), showed: true), KnownPerson(name: "Ben", secret: .random(32), showed: false)] }
            }
            let a = try? store.createAlbum("Lisbon", tint: 3); _ = try? store.createAlbum("Papers", tint: 1)
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            for n in 0..<14 {
                let img = UIGraphicsImageRenderer(size: .init(width: 900, height: 1200), format: f).image { c in
                    let h = CGFloat(n) / 14, g = CGGradient(colorsSpace: nil, colors: [UIColor(hue: h, saturation: 0.35, brightness: 0.98, alpha: 1).cgColor, UIColor(hue: (h + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.55, alpha: 1).cgColor] as CFArray, locations: nil)!
                    c.cgContext.drawLinearGradient(g, start: .zero, end: .init(x: 0, y: 1200), options: [])
                    UIColor.white.withAlphaComponent(0.85).setFill(); c.cgContext.fillEllipse(in: .init(x: 120 + n * 40, y: 150 + (n % 4) * 60, width: 170, height: 170))
                    for k in 0..<4 { UIColor(hue: h, saturation: 0.6, brightness: 0.5 - CGFloat(k) * 0.1, alpha: 1).setFill(); let p = UIBezierPath(); p.move(to: .init(x: 0, y: 1200)); for x in stride(from: 0, through: 900, by: 30) { p.addLine(to: .init(x: CGFloat(x), y: 700 + CGFloat(k) * 120 + 60 * sin(CGFloat(x) / 110 + CGFloat(n + k * 2)))) }; p.addLine(to: .init(x: 900, y: 1200)); p.fill() }
                    if n == 0 { ("RECEIPT 4471" as NSString).draw(at: .init(x: 120, y: 520), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 90), .foregroundColor: UIColor.black]) }
                    if n == 12 { UIColor(red: 0.05, green: 0.42, blue: 0.27, alpha: 1).setFill(); c.cgContext.fill(.init(x: 480, y: 80, width: 360, height: 110)); ("OAK STREET" as NSString).draw(at: .init(x: 505, y: 102), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 56), .foregroundColor: UIColor.white]) }
                }
                if let d = img.jpegData(compressionQuality: 0.85), let u = try? TemporaryCopy.write(d, "photo\(n).jpg") { var i = VaultStore.Incoming(file: u, name: "photo\(n).jpg"); i.takenAt = .now.addingTimeInterval(-Double(n) * 11 * 86_400); i.place = [[38.71, -9.14], [48.86, 2.35], [35.68, 139.69], [40.71, -74.0], [-33.92, 18.42], [51.5, -0.12], [41.39, 2.17]][n % 7]; if n == 13 { i.motion = try? await film(900, 1200) }; _ = try? await store.add(i, to: n < 5 ? a?.id : nil) }
            }
            if let u = try? await film() { _ = try? await store.add(.init(file: u, name: "waves.mov")) }
            if let u = try? TemporaryCopy.write(Data("Lease notes: deposit paid in March.".utf8), "lease.txt") { _ = try? await store.add(.init(file: u, name: "lease.txt")) }
            if args.contains("-voice"), let u = try? voice() { // a short voice note with its shape and words, for the walkthrough and the film
                var v = VaultStore.Incoming(url: u, name: "Voice note 21 Dec 2026 at 9.41.m4a", type: .mpeg4Audio); v.deleteAfter = true
                if let i = try? await store.add(v) { try? store.update { x in if let k = x.items.firstIndex(where: { $0.id == i.id }) { x.items[k].wave = (0..<72).map { UInt8(40 + 200 * abs(sin(Double($0) * 0.37) * cos(Double($0) * 0.11))) }; x.items[k].duration = 6; x.items[k].text = "Call the landlord about the deposit on Friday, and ask for the receipt." } } }
            }
            if args.contains("-office") { // a small Word file and an RTF one, to open in the viewer
                let word = "UEsDBBQAAAAIAAAAIQB5bjPX6AAAAK0BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbH1QyU7DMBD9FWuuKHHggBCK0wPLETiUDxjZk8SqN3nc0v49Tlt6QIXjzFv1+tXeO7GjzDYGBbdtB4KCjsaGScHn+rV5AMEFg0EXAyk4EMNq6NeHRCyqNrCCuZT0KCXrmTxyGxOFiowxeyz1zJNMqDc4kbzrunupYygUSlMWDxj6Zxpx64p42df3qUcmxyCeTsQlSwGm5KzGUnG5C+ZXSnNOaKvyyOHZJr6pBJBXExbk74Cz7r0Ok60h8YG5vKGvLPkVs5Em6q2vyvZ/mys94zhaTRf94pZy1MRcF/euvSAebfjpL49zD99QSwMEFAAAAAgAAAAhAJv9N+qtAAAAKQEAAAsAAABfcmVscy8ucmVsc43POw7CMAwG4KtE3mlaBoRQ0y4IqSsqB7ASN61oHkrCo7cnAwNFDIy2f3+W6/ZpZnanECdnBVRFCYysdGqyWsClP232wGJCq3B2lgQsFKFt6jPNmPJKHCcfWTZsFDCm5A+cRzmSwVg4TzZPBhcMplwGzT3KK2ri27Lc8fBpwNpknRIQOlUB6xdP/9huGCZJRydvhmz6ceIrkWUMmpKAhwuKq3e7yCzwpuarF5sXUEsDBBQAAAAIAAAAIQA6SqqnOgEAAHICAAARAAAAd29yZC9kb2N1bWVudC54bWylks9OwzAMxl8lyp2lG9Uo1drd4DQJCXiAtHH/iDaOErelPD1Jx+gkduNi5/sc/ZzEORw/+46NYF2LOuPbTcQZ6BJVq+uMv7893SWcOZJayQ41ZHwGx4/5YUoVlkMPmpgHaJdOGW+ITCqEKxvopdugAe1rFdpekpe2FhNaZSyW4Jzn953YRdFe9LLVPCALVHPIJgS7hJclFSJE98WmdJRdxuOEe0f81ik/4eiJTMk52HQuLtHcJK6sXfyHBUCMGmCj1EwS060GhgO5VsHiY6dY1Una/L/Xczuemc5IC+wDZscIF0dDWzcFDvZ2GwclnSmmfg0d/AS228doz/268et9cr88U9hwkta7hMb7cRyFLdbTaZUFEmG/6g6qq2oDUoHN+EOUBFkh0pWsB1pk9HO7y9HEZaRi/S75N1BLAQIUAxQAAAAIAAAAIQB5bjPX6AAAAK0BAAATAAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQDFAAAAAgAAAAhAJv9N+qtAAAAKQEAAAsAAAAAAAAAAAAAAIABGQEAAF9yZWxzLy5yZWxzUEsBAhQDFAAAAAgAAAAhADpKqqc6AQAAcgIAABEAAAAAAAAAAAAAAIAB7wEAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAADAAMAuQAAAFgDAAAAAA=="
                let rtf = #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs36 Allotment notes\par\fs24 Plant the garlic in November and the beans in May.\par}"#
                for (name, d) in [("moving.docx", Data(base64Encoded: word) ?? Data()), ("allotment.rtf", Data(rtf.utf8))] { if let u = try? TemporaryCopy.write(d, name) { _ = try? await store.add(.init(file: u, name: name)) } }
            }
            if args.contains("-backupdue") { try? store.update { $0.lastBackup = .now.addingTimeInterval(-40 * 86_400) } }
            if args.contains("-lived") { let u = URL.cachesDirectory.appending(path: "Vault backup"); try? FileManager.default.removeItem(at: u); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); try? await BackupService.choose(u, for: store) }
            if args.contains("-expiry") { // a passport due soon, and a licence scan whose date can be found
                var r = PrivateRecord.blank(.identity); r.title = "Passport"; r.expires = Calendar.current.date(byAdding: .day, value: 21, to: .now); try? store.save(r)
                if let u = try? TemporaryCopy.write(Data("Licence".utf8), "licence.txt"), let i = try? await store.add(.init(file: u, name: "licence.txt")) {
                    try? store.update { x in if let k = x.items.firstIndex(where: { $0.id == i.id }) { x.items[k].text = "DRIVING LICENCE\n4a. 01.03.2020\n4b. 28.02.2030" } }
                }
            }
        }
    }
}
#endif
