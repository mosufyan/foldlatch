import Foundation
import WebKit

/// What the private browser refuses to load, and what it removes from addresses.
enum WebShield {
    /// Companies whose code follows people from site to site. Blocked only when another site loads them.
    static let trackers = """
    doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagmanager.com googletagservices.com adservice.google.com connect.facebook.net facebook.net
    analytics.tiktok.com ads.linkedin.com px.ads.linkedin.com snap.licdn.com bat.bing.com clarity.ms ads-twitter.com analytics.twitter.com ct.pinterest.com sc-static.net tr.snapchat.com
    scorecardresearch.com quantserve.com quantcount.com criteo.com criteo.net taboola.com outbrain.com adnxs.com rubiconproject.com pubmatic.com openx.net casalemedia.com adsrvr.org
    amazon-adsystem.com moatads.com doubleverify.com adsafeprotected.com demdex.net omtrdc.net everesttech.net bluekai.com krxd.net rlcdn.com agkn.com mathtag.com turn.com bidswitch.net
    smartadserver.com 3lift.com sharethrough.com indexww.com lijit.com sovrn.com teads.tv yieldmo.com adform.net media.net zemanta.com
    hotjar.com hotjar.io fullstory.com mouseflow.com luckyorange.com inspectlet.com crazyegg.com logrocket.io smartlook.com
    mixpanel.com amplitude.com segment.io segment.com heapanalytics.com kissmetrics.com chartbeat.com chartbeat.net parsely.com nr-data.net branch.io app-measurement.com appsflyer.com adjust.com kochava.com
    mc.yandex.ru top-fwz1.mail.ru hm.baidu.com addthis.com sharethis.com disqusads.com fingerprint.com fpjs.io fpcdn.io
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static var rules: String {
        let dots = { (h: String) in h.replacingOccurrences(of: ".", with: "\\.") }
        var r: [[String: Any]] = [["trigger": ["url-filter": ".*", "load-type": ["third-party"]], "action": ["type": "block-cookies"]]]
        for t in trackers { r.append(["trigger": ["url-filter": "^[a-z]+://([^/:]+\\.)?\(dots(t))[/:]", "load-type": ["third-party"]], "action": ["type": "block"]]) }
        // A web page has no business talking to the router or other things on your own network.
        let home = ["localhost", "127\\.[0-9.]+", "10\\.[0-9]+\\.[0-9]+\\.[0-9]+", "192\\.168\\.[0-9]+\\.[0-9]+", "169\\.254\\.[0-9]+\\.[0-9]+", "172\\.1[6-9]\\.[0-9]+\\.[0-9]+", "172\\.2[0-9]\\.[0-9]+\\.[0-9]+", "172\\.3[01]\\.[0-9]+\\.[0-9]+", "\\[[^/]*\\]", "[^/:]+\\.local"]
        for h in home { r.append(["trigger": ["url-filter": "^[a-z]+://\(h)[/:]", "load-type": ["third-party"]], "action": ["type": "block"]]) }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: r)) ?? Data("[]".utf8), as: UTF8.self)
    }
    @MainActor private static var ready: WKContentRuleList?
    @MainActor static func load() async throws -> WKContentRuleList {
        if let ready { return ready }
        guard let l = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "shield", encodedContentRuleList: rules) else { throw VaultError.unsupported }
        ready = l; return l
    }

    private static let tags: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "twclid", "ttclid", "yclid", "igshid", "igsh", "mc_eid", "mc_cid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "oly_enc_id", "oly_anon_id", "s_cid", "li_fat_id", "epik", "srsltid"]
    /// The same address without the labels that tell a site who sent you. Nil when there was nothing to remove.
    static func cleaned(_ u: URL) -> URL? {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let q = c.percentEncodedQueryItems else { return nil }
        let keep = q.filter { let n = $0.name.lowercased(); return !tags.contains(n) && !n.hasPrefix("utm_") }
        guard keep.count < q.count else { return nil }; c.percentEncodedQueryItems = keep.isEmpty ? nil : keep; return c.url
    }
}
