import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Fetches a page's video in pieces through a connection that keeps nothing: no cache, no cookies of its own.
/// The same pieces feed the picture and the sound read ahead of it for translation.
final class BrowserFilm: NSObject, AVAssetResourceLoaderDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private static let piece: Int64 = 1 << 20
    /// No honest video is larger, and sums on sizes up to this can't overflow.
    static let most: Int64 = 1 << 40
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
    func ready(within seconds: Double = 4) async -> Bool {
        let once = Once()
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            Task { [self] in
                guard let h = url.host(), await Task.detached(operation: { Self.resolvesPublic(h) }).value, (try? await piece(0)) != nil else { once.go { c.resume(returning: false) }; return }
                once.go { c.resume(returning: true) }
            }
            Task { try? await Task.sleep(for: .seconds(seconds)); once.go { c.resume(returning: false) } }
        }
        return ok
    }
    private final class Once: @unchecked Sendable {
        private let l = NSLock(); private var done = false
        func go(_ f: () -> Void) { if l.withLock({ let was = done; done = true; return !was }) { f() } }
    }

    /// A public name can still point inside the home network: every address it gives must be on the public internet.
    static func resolvesPublic(_ host: String) -> Bool {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &list) == 0, let first = list else { return false }
        defer { freeaddrinfo(first) }
        var node: UnsafeMutablePointer<addrinfo>? = first, seen = false
        while let n = node {
            node = n.pointee.ai_next
            guard let a = n.pointee.ai_addr else { continue }
            switch Int32(n.pointee.ai_family) {
            case AF_INET:
                let b = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin_addr) { Array($0) } }
                guard isPublic(b) else { return false }; seen = true
            case AF_INET6:
                let b = a.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) } }
                guard isPublic(b) else { return false }; seen = true
            default: continue
            }
        }
        return seen
    }
    static func isPublic(_ b: [UInt8]) -> Bool {
        if b.count == 4 {
            switch (b[0], b[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (192, 168), (172, 16...31), (100, 64...127), (198, 18...19), (224...255, _): return false
            case (192, 0) where b[2] == 0 || b[2] == 2: return false
            default: return true
            }
        }
        guard b.count == 16 else { return false }
        // An IPv4 address carried in IPv6, or reached through an IPv6-only network's translator.
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 255 && b[11] == 255 { return isPublic(Array(b[12...])) }
        if b[0..<12].elementsEqual([0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]) { return isPublic(Array(b[12...])) }
        return b[0] & 0xe0 == 0x20 && !(b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8)
    }

    /// Checks that a site's answer is exactly the piece asked for, and gives the whole file's length.
    static func length(of range: String, from: Int64, got: Int, was: Int64) -> Int64? {
        let parts = range.split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "bytes" else { return nil }
        let halves = parts[1].split(separator: "/")
        guard halves.count == 2, let all = Int64(halves[1]), all > 0, all <= most, was == 0 || was == all else { return nil }
        let span = halves[0].split(separator: "-").compactMap { Int64($0) }
        guard span.count == 2, span[0] == from, span[1] < all, span[1] - span[0] + 1 == Int64(got), span[1] == min(all, from + piece) - 1 else { return nil }
        return all
    }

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
        let path = u.path.isEmpty ? "/" : u.path, fits = path == c.path || (path.hasPrefix(c.path) && (c.path.hasSuffix("/") || path.dropFirst(c.path.count).first == "/"))
        return (h == bare || (d.hasPrefix(".") && h.hasSuffix("." + bare))) && fits
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? {
        guard let u = n.url, u.scheme?.lowercased() == "https", u.user() == nil, let h = u.host(), Self.open(h), await Task.detached(operation: { Self.resolvesPublic(h) }).value else { return nil }
        var n = n; n.setValue(nil, forHTTPHeaderField: "Cookie")
        n.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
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
            // Made under the lock, so it can't come after the connection has been closed.
            let task: URLSessionDataTask = try lock.withLock {
                if shut { throw CancellationError() }
                return session.dataTask(with: request(url, from: k * Self.piece))
            }
            let box = Box(most: Int(Self.piece)); task.delegate = box
            let (d, h) = try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { box.start($0); task.resume() } } onCancel: { task.cancel() }
            let was = lock.withLock { length }
            guard !d.isEmpty, let range = h.value(forHTTPHeaderField: "Content-Range"), let all = Self.length(of: range, from: k * Self.piece, got: d.count, was: was) else { throw URLError(.cannotDecodeContentData) }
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
        guard n > 0 else { r.finishLoading(with: URLError(.resourceUnavailable)); return true }
        guard let d = r.dataRequest else { r.finishLoading(); return true }
        let start = d.requestedOffset
        guard start >= 0, start <= n else { r.finishLoading(with: URLError(.badURL)); return true }
        let end = d.requestsAllDataToEndOfResource ? n : min(n, start + Int64(max(0, min(d.requestedLength, Int(Self.most)))))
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
