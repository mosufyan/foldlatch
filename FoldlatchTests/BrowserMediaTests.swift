import WebKit
import XCTest
@testable import Foldlatch

/// The private browser saves the best copy a page offers, not the small preview it happens to show.
@MainActor final class BrowserMediaTests: XCTestCase {
    private func scan(_ html: String) async throws -> [Browser.Found] {
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844)), nav = Loaded()
        w.navigationDelegate = nav; w.loadHTMLString(html, baseURL: URL(string: "https://example.com/gallery/"))
        try await nav.wait()
        return Browser.found(in: try await w.evaluateJavaScript(Browser.mediaScript) as? [[Any]] ?? [])
    }
    func testItPicksTheLargestPhotoAndTheBestVideo() async throws {
        let f = try await scan("""
        <img src="s.jpg" srcset="s.jpg 400w, l.jpg 2400w, m.jpg 1200w">
        <a href="/full/b-big.jpg"><img src="b-thumb.jpg"></a>
        <img src="blank.gif" data-src="lazy-real.jpg">
        <picture><source srcset="p-800.webp 800w, p-3000.webp 3000w"><img src="p.jpg"></picture>
        <img src="icon.png">
        <video poster="v.jpg"><source src="/2024/v-480.mp4" label="480p"><source src="/2024/v-1080.mp4" label="1080p"><source src="/2024/v-720.mp4" label="720p"></video>
        """)
        let photos = Set(f.filter { !$0.video }.map(\.url.absoluteString)), video = try XCTUnwrap(f.first(where: \.video))
        XCTAssertEqual(photos, ["https://example.com/gallery/l.jpg", "https://example.com/full/b-big.jpg", "https://example.com/gallery/lazy-real.jpg", "https://example.com/gallery/p-3000.webp"])
        XCTAssertEqual(video.url.absoluteString, "https://example.com/2024/v-1080.mp4"); XCTAssertEqual(video.height, 1080)
        XCTAssertEqual(video.poster?.absoluteString, "https://example.com/gallery/v.jpg")
    }
    func testStreamsAndUnknownSmallPicturesAreLeftOut() async throws {
        let f = try await scan(#"<img src="unknown.jpg"><video src="live.m3u8"></video><img srcset="tiny.jpg 120w">"#)
        XCTAssertEqual(f.count, 0)
    }
}

private final class Loaded: NSObject, WKNavigationDelegate {
    private var done: CheckedContinuation<Void, Error>?, finished = false
    func wait() async throws { if finished { return }; try await withCheckedThrowingContinuation { done = $0 } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished = true; done?.resume(); done = nil }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { done?.resume(throwing: e); done = nil }
}
