import AVFoundation
import SwiftUI

/// Draws its content where screenshots, recordings and mirrored screens come out empty.
/// iOS has a public way to do this for pictures and film (used below) but none for text, so text is drawn inside the part of a password field that iOS hides.
struct Shield<Content: View>: UIViewControllerRepresentable {
    @ViewBuilder var content: Content
    func makeUIViewController(context: Context) -> ShieldController<Content> { .init(content) }
    func updateUIViewController(_ c: ShieldController<Content>, context: Context) { c.host.rootView = content }
}
final class ShieldController<Content: View>: UIViewController {
    let host: UIHostingController<Content>
    private let field = UITextField()
    init(_ c: Content) { host = .init(rootView: c); super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    /// Nil if a future iOS builds password fields differently. Pictures and film stay protected even then.
    static func canvas(of f: UITextField) -> UIView? { f.isSecureTextEntry = true; f.layoutIfNeeded(); return f.subviews.first }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .clear; var box = Self.canvas(of: field) ?? UIView()
        #if DEBUG
        if TestSupport.showsAll { box = UIView() }
        #endif
        box.removeFromSuperview(); box.subviews.forEach { $0.removeFromSuperview() }; box.isUserInteractionEnabled = true
        addChild(host); host.view.backgroundColor = .clear; host.safeAreaRegions = []
        for (v, p) in [(box, view!), (host.view!, box)] { p.addSubview(v); v.translatesAutoresizingMaskIntoConstraints = false; NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: p.topAnchor), v.bottomAnchor.constraint(equalTo: p.bottomAnchor), v.leadingAnchor.constraint(equalTo: p.leadingAnchor), v.trailingAnchor.constraint(equalTo: p.trailingAnchor)]) }
        host.didMove(toParent: self)
    }
}

/// A layer iOS itself keeps out of every capture.
final class SealedLayerView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var screen: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    private var last: CVPixelBuffer?
    override init(frame: CGRect) {
        super.init(frame: frame); screen.videoGravity = .resizeAspect; screen.preventsCapture = true
        #if DEBUG
        if TestSupport.showsAll { screen.preventsCapture = false }
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ b: CVPixelBuffer) {
        last = b; if screen.sampleBufferRenderer.requiresFlushToResumeDecoding { screen.sampleBufferRenderer.flush() }
        var f: CMFormatDescription?; CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: b, formatDescriptionOut: &f); guard let f else { return }
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid), s: CMSampleBuffer?; CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: b, formatDescription: f, sampleTiming: &t, sampleBufferOut: &s); guard let s else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary] { a.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        screen.sampleBufferRenderer.enqueue(s)
    }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil, let last { show(last) } }
    func wipe() { last = nil; screen.sampleBufferRenderer.flush(removingDisplayedImage: true) {} }
}
struct SealedPicture: UIViewRepresentable {
    let image: CGImage
    func makeUIView(context: Context) -> SealedLayerView { let v = SealedLayerView(); if let b = Self.buffer(image) { v.show(b) }; return v }
    func updateUIView(_ v: SealedLayerView, context: Context) {}
    static func dismantleUIView(_ v: SealedLayerView, coordinator: ()) { v.wipe() }
    static func buffer(_ i: CGImage) -> CVPixelBuffer? {
        var b: CVPixelBuffer?; CVPixelBufferCreate(nil, i.width, i.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b); guard let b else { return nil }
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }; let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        CVBufferSetAttachment(b, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate); c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return b
    }
}

/// Plays a film that exists only in memory, and hands each picture to the sealed layer.
@MainActor final class MemoryFilm: NSObject {
    let player: AVPlayer
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    private let source: Source, item: AVPlayerItem
    private var link: CADisplayLink?
    weak var view: SealedLayerView?
    var loop = false
    private var ended: NSObjectProtocol?
    init(_ d: Data) {
        source = Source(d); let a = AVURLAsset(url: URL(string: "foldlatch-memory://film/\(UUID().uuidString)")!); a.resourceLoader.setDelegate(source, queue: source.queue); item = AVPlayerItem(asset: a); player = AVPlayer(playerItem: item); player.allowsExternalPlayback = false; super.init(); item.add(output)
        Task { if let c = try? await AVVideoComposition.videoComposition(withPropertiesOf: a) { item.videoComposition = c } } // turns the picture the right way up
        let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self, self.loop { self.player.seek(to: .zero); self.player.play() } } }
    }
    @objc private func tick(_ l: CADisplayLink) { let t = output.itemTime(forHostTime: l.targetTimestamp); if output.hasNewPixelBuffer(forItemTime: t), let b = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { view?.show(b) } }
    func stop() { ended.map(NotificationCenter.default.removeObserver); ended = nil; link?.invalidate(); link = nil; player.pause(); player.replaceCurrentItem(with: nil); view?.wipe() }
    private final class Source: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let data: Data, queue = DispatchQueue(label: "chat.film"); init(_ d: Data) { data = d }
        func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
            if let i = r.contentInformationRequest { i.contentType = "public.mpeg-4"; i.contentLength = Int64(data.count); i.isByteRangeAccessSupported = true }
            if let d = r.dataRequest { let a = min(data.count, max(0, Int(d.requestedOffset))), e = d.requestsAllDataToEndOfResource ? data.count : min(data.count, a + d.requestedLength); d.respond(with: data.subdata(in: a..<e)) }; r.finishLoading(); return true
        }
    }
}
struct SealedFilm: UIViewRepresentable { let film: MemoryFilm
    func makeUIView(context: Context) -> SealedLayerView { let v = SealedLayerView(); film.view = v; return v }
    func updateUIView(_ v: SealedLayerView, context: Context) {}
    static func dismantleUIView(_ v: SealedLayerView, coordinator: ()) { v.wipe() }
}
