import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Fetches a page's video in pieces through a connection that keeps nothing: no cache, no cookies of its own.
/// The same pieces feed the picture and the sound read ahead of it for translation.
final class BrowserFilm: NSObject, AVAssetResourceLoaderDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private static let piece: Int64 = 1 << 20
    private let url: URL, headers: [String: String], cookies: [HTTPCookie]
    private let queue = DispatchQueue(label: "browser.film")
    private var session: URLSession!
    private let lock = NSLock()
    private var kept: [Int64: Data] = [:], order: [Int64] = [], asked: [Int64: Task<Data, Error>] = [:]
    private var length: Int64 = 0, type = UTType.mpeg4Movie.identifier, shut = false

    /// A plain video file on the public web. Streams cut into pieces stay in the page.
    static func usable(_ s: String) -> URL? {
        guard let u = URL(string: s), u.scheme?.lowercased() == "https", u.user() == nil, let h = u.host()?.lowercased(), Self.open(h) else { return nil }
        let x = u.pathExtension.lowercased()
        return ["", "mp4", "m4v", "mov"].contains(x) ? u : nil
    }
    /// Public, named sites only, and none of the trackers the browser blocks.
    static func open(_ h: String) -> Bool {
        let h = h.lowercased(); return !LinkCheck.isPrivate(h) && !WebShield.trackers.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    init?(_ url: URL, page: URL?, agent: String?, cookies: [HTTPCookie]) {
        self.url = url
        // The browser's cookies go along only to the page's own site, as WebKit itself would send them.
        let own = page?.host().map { LinkCheck.site($0.lowercased()) } == url.host().map { LinkCheck.site($0.lowercased()) }
        self.cookies = own ? cookies.filter { c in (c.expiresDate ?? .distantFuture) > .now } : []
        var h: [String: String] = [:]
        if let agent { h["User-Agent"] = agent }
        // Only the page's site, as browsers do, never its full address.
        if let page, let host = page.host() { h["Referer"] = "https://\(host)/" }
        headers = h; super.init()
        let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil; c.urlCache = nil; c.timeoutIntervalForRequest = 15; c.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }
    /// Checks the site hands out pieces of a video before the player takes over from the page.
    func ready() async -> Bool { (try? await piece(0)) != nil }

    func asset() -> AVURLAsset {
        let a = AVURLAsset(url: URL(string: "foldlatch-web://film/\(UUID().uuidString)")!); a.resourceLoader.setDelegate(self, queue: queue); return a
    }
    func close() { lock.withLock { shut = true; kept = [:]; order = []; asked.values.forEach { $0.cancel() }; asked = [:] }; session.invalidateAndCancel() }

    private func request(_ u: URL, from: Int64) -> URLRequest {
        var r = URLRequest(url: u); r.httpShouldHandleCookies = false
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("bytes=\(from)-\(from + Self.piece - 1)", forHTTPHeaderField: "Range")
        let mine = cookies.filter { Self.matches($0, u) }
        if !mine.isEmpty, let c = HTTPCookie.requestHeaderFields(with: mine)["Cookie"] { r.setValue(c, forHTTPHeaderField: "Cookie") }
        return r
    }
    static func matches(_ c: HTTPCookie, _ u: URL) -> Bool {
        guard let h = u.host()?.lowercased() else { return false }
        let d = c.domain.lowercased(), bare = d.hasPrefix(".") ? String(d.dropFirst()) : d
        return (h == bare || h.hasSuffix("." + bare)) && (u.path.isEmpty ? "/" : u.path).hasPrefix(c.path)
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? {
        guard let u = n.url, u.scheme?.lowercased() == "https", u.user() == nil, let h = u.host(), Self.open(h) else { return nil }
        var n = n; n.setValue(nil, forHTTPHeaderField: "Cookie")
        let mine = cookies.filter { Self.matches($0, u) }
        if !mine.isEmpty, let c = HTTPCookie.requestHeaderFields(with: mine)["Cookie"] { n.setValue(c, forHTTPHeaderField: "Cookie") }
        return n
    }

    private func piece(_ k: Int64) async throws -> Data {
        let job: Task<Data, Error> = try lock.withLock {
            if shut { throw CancellationError() }
            if let d = kept[k] { return Task { d } }
            if let t = asked[k] { return t }
            let t = Task { try await self.fetch(k) }; asked[k] = t; return t
        }
        let d = try await job.value
        lock.withLock {
            asked[k] = nil; guard !shut, kept[k] == nil else { return }
            kept[k] = d; order.append(k); if order.count > 40 { kept[order.removeFirst()] = nil }
        }
        return d
    }
    private func fetch(_ k: Int64) async throws -> Data {
        do {
            let task = session.dataTask(with: request(url, from: k * Self.piece)), box = Box(most: Int(Self.piece)); task.delegate = box
            let (d, h) = try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { box.start($0); task.resume() } } onCancel: { task.cancel() }
            guard !d.isEmpty, let range = h.value(forHTTPHeaderField: "Content-Range"), let all = range.split(separator: "/").last.flatMap({ Int64($0) }) else { throw URLError(.cannotDecodeContentData) }
            let mime = (h.mimeType ?? "").lowercased()
            guard mime.hasPrefix("video/") || mime == "application/octet-stream" || mime == "binary/octet-stream" || mime == "application/mp4" else { throw URLError(.cannotDecodeContentData) }
            lock.withLock { length = all; type = mime.contains("quicktime") || url.pathExtension.lowercased() == "mov" ? UTType.quickTimeMovie.identifier : UTType.mpeg4Movie.identifier }
            return d
        } catch { lock.withLock { asked[k] = nil }; throw error }
    }

    /// Takes in one piece, and hangs up at once on a site that tries to send the whole file.
    private final class Box: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let most: Int; private var data = Data(), answer: HTTPURLResponse?, done: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        init(most: Int) { self.most = most; data.reserveCapacity(most) }
        func start(_ c: CheckedContinuation<(Data, HTTPURLResponse), Error>) { done = c }
        func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse) async -> URLSession.ResponseDisposition {
            guard let h = r as? HTTPURLResponse, h.statusCode == 206 else { return .cancel }; answer = h; return .allow
        }
        func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) { data.append(d); if data.count > most { answer = nil; t.cancel() } }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
            let c = done; done = nil
            if let e { c?.resume(throwing: e) } else if let answer { c?.resume(returning: (data, answer)) } else { c?.resume(throwing: URLError(.badServerResponse)) }
        }
    }

    func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        let (n, t) = lock.withLock { (length, type) }
        if let i = r.contentInformationRequest { i.contentType = t; i.contentLength = n; i.isByteRangeAccessSupported = true }
        guard let d = r.dataRequest else { r.finishLoading(); return true }
        let start = d.requestedOffset, end = d.requestsAllDataToEndOfResource ? n : min(n, start + Int64(d.requestedLength))
        Task {
            var at = start
            do {
                while at < end {
                    if r.isCancelled { return }
                    let k = at / Self.piece, p = try await piece(k), o = Int(at - k * Self.piece)
                    guard o < p.count else { throw URLError(.badServerResponse) }
                    let c = min(p.count - o, Int(end - at))
                    d.respond(with: p.subdata(in: p.startIndex + o..<p.startIndex + o + c)); at += Int64(c)
                    // The next piece is on its way before it's needed.
                    if at < end, at % Self.piece == 0 { let next = at / Self.piece; Task { _ = try? await self.piece(next) } }
                }
                if !r.isCancelled { r.finishLoading() }
            } catch { if !r.isCancelled { r.finishLoading(with: error) } }
        }
        return true
    }
}
