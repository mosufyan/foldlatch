import AVFoundation
import UIKit

/// A sheet of small stills from across a YouTube video, as the site lists them.
struct Storyboard: Equatable, Sendable {
    let base: String, level: Int, width: Int, height: Int, count: Int, columns: Int, rows: Int, every: Double, name: String, key: String
    init?(_ spec: String) {
        let bits = spec.split(separator: "|").map(String.init)
        guard bits.count > 1, let u = URL(string: bits[0]), u.scheme == "https", let h = u.host()?.lowercased(), Self.owns(h) else { return nil }
        var best: (Int, [String])?
        for (i, b) in bits.dropFirst().enumerated() {
            let f = b.split(separator: "#", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 8, let w = Int(f[0]), (40...400).contains(w), let e = Int(f[5]), e > 0 else { continue }
            if best == nil || w > Int(best!.1[0])! { best = (i, f) }
        }
        guard let (i, f) = best, let w = Int(f[0]), let ht = Int(f[1]), let c = Int(f[2]), let co = Int(f[3]), let r = Int(f[4]), let e = Double(f[5]),
              (20...400).contains(ht), c > 0, (1...20).contains(co), (1...20).contains(r) else { return nil }
        base = bits[0]; level = i; width = w; height = ht; count = c; columns = co; rows = r; every = e / 1000; name = f[6]; key = f[7]
    }
    static func owns(_ h: String?) -> Bool { h.map { $0 == "ytimg.com" || $0.hasSuffix(".ytimg.com") } ?? false }
    /// Which sheet and where on it a moment is.
    func place(_ t: Double) -> (sheet: Int, x: Int, y: Int) {
        let k = min(max(0, Int(t / every)), count - 1), per = columns * rows, o = k % per
        return (k / per, (o % columns) * width, (o / columns) * height)
    }
    func sheet(_ n: Int) -> URL? {
        let s = base.replacingOccurrences(of: "$L", with: String(level)).replacingOccurrences(of: "$N", with: name.replacingOccurrences(of: "$M", with: String(n)))
        guard var c = URLComponents(string: s) else { return nil }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "sigh", value: key)]
        return c.url
    }
}

/// Stills for the moment being dragged to.
@MainActor final class FilmPreview {
    private var maker: AVAssetImageGenerator?
    private var board: Storyboard?, looked = false
    private var sheets: [Int: CGImage] = [:]
    private var session: URLSession?
    private var stills: [Int: UIImage] = [:]
    weak var page: PageVideo?
    var agent = ""

    func use(_ a: AVAsset) {
        let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 320, height: 320)
        g.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600); g.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        maker = g; stills = [:]
    }
    func forget() { maker = nil; stills = [:] }
    func close() { maker?.cancelAllCGImageGeneration(); maker = nil; session?.invalidateAndCancel(); session = nil; sheets = [:]; stills = [:]; board = nil }

    func still(at t: Double) async -> UIImage? {
        let slot = Int(t / 2)
        if let s = stills[slot] { return s }
        var out: UIImage?
        if let maker {
            out = (try? await maker.image(at: CMTime(seconds: t, preferredTimescale: 600)).image).map { UIImage(cgImage: $0) }
        } else if let page {
            if !looked { looked = true; board = (await page.call("board") as? String).flatMap(Storyboard.init) }
            if let board { out = await cut(board, t) }
            else if let s = await page.call("still", t) as? String, s.hasPrefix("data:image/jpeg;base64,"), s.count < 400_000, let d = Data(base64Encoded: String(s.dropFirst(23))) { out = UIImage(data: d) }
        }
        if let out { if stills.count > 80 { stills = [:] }; stills[slot] = out }
        return out
    }
    /// A still comes straight from where the page said, or not at all.
    private final class Still: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? { nil }
    }
    private func cut(_ b: Storyboard, _ t: Double) async -> UIImage? {
        let p = b.place(t)
        var sheet = sheets[p.sheet]
        if sheet == nil, let u = b.sheet(p.sheet) {
            if session == nil {
                let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil; c.urlCache = nil; c.timeoutIntervalForRequest = 6
                // Asks as the page itself does. Left alone, iOS would put this app's name in every request.
                c.httpAdditionalHeaders = ["User-Agent": agent.isEmpty ? "Mozilla/5.0" : agent]
                session = URLSession(configuration: c, delegate: Still(), delegateQueue: nil)
            }
            guard let session, let (d, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 2_000_000,
                  Storyboard.owns(r.url?.host()?.lowercased()), let img = UIImage(data: d)?.cgImage else { return nil }
            if sheets.count > 12 { sheets = [:] }
            sheets[p.sheet] = img; sheet = img
        }
        guard let sheet, let one = sheet.cropping(to: CGRect(x: p.x, y: p.y, width: b.width, height: b.height)) else { return nil }
        return UIImage(cgImage: one)
    }
}
