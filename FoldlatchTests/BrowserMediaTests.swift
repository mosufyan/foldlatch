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
    func testIconsWithSharperCopiesStayOut() async throws {
        let f = try await scan(#"<img src="speaker.png" srcset="speaker@2x.png 2x" width="60" height="60"><img src="logo.png" srcset="logo-3x.png 3x" width="120">"#)
        XCTAssertEqual(f.count, 0, "a 2x copy of a 60-pixel icon is still an icon")
    }
    func testALinkToAPageAboutThePhotoIsSkipped() async throws {
        let f = try await scan(#"<a href="/wiki/File:Falls.JPG"><img src="//thumb.example.org/250px-Falls.JPG" srcset="//thumb.example.org/500px-Falls.JPG 2x" width="250" height="385"></a>"#)
        let p = try XCTUnwrap(f.first)
        XCTAssertEqual(p.url.absoluteString, "https://thumb.example.org/500px-Falls.JPG", "a page about the photo isn't the photo")
        XCTAssertEqual(p.others.first?.absoluteString, "https://thumb.example.org/250px-Falls.JPG", "the copy shown is kept to fall back on")
    }
    func testSmallGalleryPhotosAreFoundInALargerCopy() async throws {
        let f = try await scan(#"<a href="/wiki/File:Falls.jpg"><img src="//thumb.example.org/thumb/9/9d/Falls.jpg/120px-Falls.jpg?utm_source=x" srcset="//thumb.example.org/thumb/9/9d/Falls.jpg/240px-Falls.jpg 2x" width="100" height="75" data-file-width="3448" data-file-height="2586"></a>"#)
        let p = try XCTUnwrap(f.first, "a gallery thumbnail of a large photo is still a photo")
        XCTAssertEqual(p.url.absoluteString, "https://thumb.example.org/thumb/9/9d/Falls.jpg/1920px-Falls.jpg")
        XCTAssertTrue(p.others.contains { $0.absoluteString.contains("240px-") }, "smaller copies stay as fallbacks")
    }
    func testPhotosWaitingToLoadOnScrollAreFound() async throws {
        let f = try await scan("""
        <span class="lazy-image-placeholder" data-src="//upload.example.org/thumb/500px-Falls.jpg" data-srcset="//upload.example.org/thumb/750px-Falls.jpg 1.5x, //upload.example.org/thumb/1000px-Falls.jpg 2x" data-width="500" data-height="375"></span>
        <span class="lazy-image-placeholder" data-src="//upload.example.org/thumb/40px-Flag.png" data-width="40"></span>
        """)
        XCTAssertEqual(f.map(\.url.absoluteString), ["https://upload.example.org/thumb/1000px-Falls.jpg"], "the sharpest copy, and no little flag")
    }
}

private final class Loaded: NSObject, WKNavigationDelegate {
    private var done: CheckedContinuation<Void, Error>?, finished = false
    func wait() async throws { if finished { return }; try await withCheckedThrowingContinuation { done = $0 } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finished = true; done?.resume(); done = nil }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { done?.resume(throwing: e); done = nil }
}
