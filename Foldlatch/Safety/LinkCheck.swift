import Foundation

/// One thing worth knowing about a link, code or message.
struct Finding: Identifiable, Equatable, Sendable {
    enum Level: Int, Comparable, Sendable { case note, caution, danger; static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue } }
    var id: String { text }
    let level: Level, text: String
}

/// Looks for the tricks scam links use. Everything here runs on the phone and sends nothing.
/// It can find warning signs. It can never prove that a link is safe, and the wording must never say so.
enum LinkCheck {
    /// Names scammers copy most, with the sites that really belong to them.
    static let brands: [String: [String]] = [
        "paypal": ["paypal.com", "paypal.me"], "apple": ["apple.com", "apple.co"], "icloud": ["icloud.com"], "google": ["google.com", "goo.gl", "g.co", "withgoogle.com"], "gmail": ["gmail.com"], "microsoft": ["microsoft.com", "microsoftonline.com"], "outlook": ["outlook.com"], "office365": ["office.com"],
        "amazon": ["amazon.com", "amzn.to", "amazonaws.com"], "netflix": ["netflix.com"], "facebook": ["facebook.com", "fb.com"], "instagram": ["instagram.com"], "whatsapp": ["whatsapp.com", "wa.me"], "telegram": ["telegram.org", "t.me"], "linkedin": ["linkedin.com", "lnkd.in"], "tiktok": ["tiktok.com"], "snapchat": ["snapchat.com"], "discord": ["discord.com", "discord.gg", "discordapp.com"],
        "coinbase": ["coinbase.com"], "binance": ["binance.com"], "kraken": ["kraken.com"], "metamask": ["metamask.io"], "ledger": ["ledger.com"], "trezor": ["trezor.io"], "trustwallet": ["trustwallet.com"],
        "chase": ["chase.com"], "wellsfargo": ["wellsfargo.com"], "bankofamerica": ["bankofamerica.com"], "citibank": ["citi.com", "citibank.com"], "capitalone": ["capitalone.com"], "hsbc": ["hsbc.com"], "barclays": ["barclays.com"], "santander": ["santander.com"], "revolut": ["revolut.com"], "venmo": ["venmo.com"], "cashapp": ["cash.app"], "zelle": ["zellepay.com"], "stripe": ["stripe.com"], "klarna": ["klarna.com"],
        "paytm": ["paytm.com"], "phonepe": ["phonepe.com"], "onlinesbi": ["onlinesbi.sbi"], "hdfcbank": ["hdfcbank.com"], "icicibank": ["icicibank.com"], "axisbank": ["axisbank.com"], "irctc": ["irctc.co.in"], "flipkart": ["flipkart.com"], "emiratesnbd": ["emiratesnbd.com"],
        "dhl": ["dhl.com"], "ups": ["ups.com"], "irs": ["irs.gov"], "fedex": ["fedex.com"], "usps": ["usps.com"], "royalmail": ["royalmail.com"], "evri": ["evri.com"], "ebay": ["ebay.com"], "walmart": ["walmart.com"], "booking": ["booking.com"], "airbnb": ["airbnb.com"], "spotify": ["spotify.com"], "dropbox": ["dropbox.com"], "docusign": ["docusign.com", "docusign.net"], "steamcommunity": ["steamcommunity.com"], "steampowered": ["steampowered.com"], "roblox": ["roblox.com"], "github": ["github.com", "github.io"], "coinbasepro": ["coinbase.com"]]
    static let shorteners: Set<String> = ["bit.ly", "tinyurl.com", "t.co", "goo.gl", "ow.ly", "is.gd", "buff.ly", "rebrand.ly", "cutt.ly", "shorturl.at", "rb.gy", "t.ly", "s.id", "tiny.cc", "bl.ink", "lnkd.in", "amzn.to", "short.io", "v.gd", "qrco.de", "qr.link", "me-qr.com", "scan.page", "l.ead.me", "soo.gd", "clck.ru", "urlz.fr", "bit.do", "dub.sh", "linktr.ee", "wp.me", "fb.me", "youtu.be", "t.me", "wa.me", "smarturl.it", "shorte.st", "adf.ly", "tr.ee"]
    /// Endings under which anyone can put a page, so the owner is the name just before them.
    static let shared: Set<String> = ["github.io", "gitlab.io", "pages.dev", "workers.dev", "web.app", "firebaseapp.com", "vercel.app", "netlify.app", "herokuapp.com", "onrender.com", "blogspot.com", "weebly.com", "wixsite.com", "square.site", "glitch.me", "repl.co", "replit.app", "surge.sh", "ngrok.io", "ngrok-free.app", "trycloudflare.com", "r2.dev", "azurewebsites.net", "blob.core.windows.net", "webflow.io", "framer.app", "carrd.co", "godaddysites.com", "duckdns.org", "s3.amazonaws.com"]
    /// Pages and forms anyone can make on a big company's own address.
    static let anyone: Set<String> = ["sites.google.com", "docs.google.com", "drive.google.com", "forms.gle", "forms.office.com", "script.google.com", "storage.googleapis.com", "1drv.ms"]
    /// Country endings sold to anyone, anywhere. "paypal.co" says nothing about Colombia.
    private static let loose: Set<String> = ["co", "io", "me", "tv", "cc", "ai", "tk", "ml", "ga", "cf", "gq", "pw", "ws", "to", "sh", "gg", "fm", "am", "la", "ly", "su"]
    private static let twoPart: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu", "gob", "gouv", "or", "ne", "go", "nic", "gen", "ind", "firm", "ltd", "plc", "sch", "nhs", "police", "bank"]
    private static let cheap: Set<String> = ["zip", "mov", "top", "xyz", "icu", "cfd", "sbs", "rest", "click", "link", "buzz", "tk", "ml", "ga", "cf", "gq", "cyou", "quest", "monster", "vip", "lol", "bond", "win", "loan", "pw", "cc", "live", "shop", "online", "site", "store"]
    private static let bait: Set<String> = ["login", "signin", "secure", "security", "verify", "verification", "account", "support", "update", "wallet", "pay", "payment", "billing", "help", "alert", "refund", "kyc", "confirm", "unlock", "recovery", "service", "customer", "auth", "id", "bonus", "gift", "prize", "claim", "track", "delivery", "parcel", "redelivery"]
    private static let files: [String: String] = ["mobileconfig": "installs settings that can watch or redirect your phone’s traffic", "ipa": "is an app from outside the App Store", "apk": "is an Android app from outside its store", "exe": "is a Windows program", "msi": "is a Windows program", "scr": "is a Windows program", "bat": "is a Windows script", "ps1": "is a Windows script", "dmg": "is a Mac program", "pkg": "is a Mac program", "vbs": "is a script", "iso": "is a disk image", "lnk": "is a Windows shortcut"]

    /// The part someone had to register: "a.b.example.co.uk" gives "example.co.uk", "me.github.io" gives "me.github.io".
    static func site(_ host: String) -> String {
        if isNumeric(plainHost(host)) { return plainHost(host) }
        let p = host.lowercased().split(separator: ".").map(String.init); guard p.count > 2 else { return p.joined(separator: ".") }
        for n in stride(from: min(4, p.count - 1), through: 2, by: -1) where shared.contains(p.suffix(n).joined(separator: ".")) { return p.suffix(n + 1).joined(separator: ".") }
        return p.suffix(p.last!.count == 2 && twoPart.contains(p[p.count - 2]) ? 3 : 2).joined(separator: ".")
    }
    /// "1.1.1.1." and "1.1.1.1" are the same place.
    private static func plainHost(_ h: String) -> String { h.hasSuffix(".") ? String(h.dropLast()) : h }
    /// A web address the way browsers read it: before any ? or #, every \ is a /, and it doesn't matter how many follow "https:".
    static func tidy(_ text: String) -> String {
        guard let m = text.range(of: #"^https?:[/\\]*"#, options: [.regularExpression, .caseInsensitive]) else { return text }
        let rest = text[m.upperBound...], end = rest.firstIndex { "?#".contains($0) } ?? rest.endIndex
        return text[m].prefix { $0 != ":" } + "://" + rest[..<end].replacingOccurrences(of: "\\", with: "/") + rest[end...]
    }
    /// Whether an address leans on browsers reading \ as /. Honest ones never do, and it makes the wrong site look like the right one.
    static func isBent(_ text: String) -> Bool { text.range(of: #"\bhttps?:[^\s?#]*\\"#, options: [.regularExpression, .caseInsensitive]) != nil }
    static func address(_ text: String) -> URL? {
        let t = tidy(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !t.isEmpty, t.count < 8000, !t.contains(where: \.isWhitespace), let u = URL(string: t.contains("://") ? t : "https://" + t), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), let h = u.host(), h.contains(".") || isNumeric(h) || h.lowercased() == "localhost" else { return nil }
        return u
    }
    /// What the letters look like, so "pаypa1" with a Cyrillic а gives "paypal".
    static func skeleton(_ s: String) -> String {
        let alike: [Character: Character] = ["а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ј": "j", "ѕ": "s", "ԁ": "d", "һ": "h", "ӏ": "l", "ո": "n", "ν": "v", "ο": "o", "α": "a", "ρ": "p", "ι": "i", "κ": "k", "τ": "t", "υ": "u", "ɡ": "g", "ı": "i", "ɑ": "a", "ᴀ": "a", "ʙ": "b", "ƅ": "b", "ᴄ": "c", "ᴅ": "d", "ᴇ": "e", "ɢ": "g", "ց": "g", "ʜ": "h", "հ": "h", "ɪ": "i", "ɩ": "i", "ᴊ": "j", "ᴋ": "k", "ʟ": "l", "ᴍ": "m", "ɴ": "n", "ᴏ": "o", "օ": "o", "ᴘ": "p", "ƿ": "p", "ԛ": "q", "զ": "q", "ʀ": "r", "ꜱ": "s", "ᴛ": "t", "ᴜ": "u", "ս": "u", "ᴠ": "v", "ʋ": "v", "ᴡ": "w", "ԝ": "w", "ʏ": "y", "ᴢ": "z", "ł": "l", "ø": "o", "đ": "d", "к": "k", "м": "m", "т": "t", "в": "b", "н": "h", "0": "o", "1": "l", "3": "e", "4": "a", "5": "s", "7": "t"]
        return String(s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).map { alike[$0] ?? $0 }).replacingOccurrences(of: "rn", with: "m").replacingOccurrences(of: "vv", with: "w")
    }
    /// Letters, accent marks and digits of any language belong in a site's name. Dashes, slashes and signs don't.
    static func nameScalar(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber: true
        default: false
        }
    }
    /// Turns "xn--pypal-4ve" back into the letters it shows.
    static func shownLetters(_ host: String) -> String { host.split(separator: ".", omittingEmptySubsequences: false).map { $0.lowercased().hasPrefix("xn--") ? punycode(String($0.dropFirst(4)).lowercased()) ?? String($0) : String($0) }.joined(separator: ".") }
    private static func punycode(_ s: String) -> String? {
        var out: [UInt32] = [], rest = Substring(s); if let d = s.lastIndex(of: "-") { out = s[..<d].unicodeScalars.map(\.value); rest = s[s.index(after: d)...] }
        var n = 128, i = 0, bias = 72, c = Array(rest.utf8)[...]; guard s.count < 64 else { return nil }
        while !c.isEmpty {
            let old = i; var w = 1, k = 36
            while true { guard let b = c.popFirst() else { return nil }; let d = b >= 97 && b <= 122 ? Int(b) - 97 : b >= 48 && b <= 57 ? Int(b) - 22 : -1; guard d >= 0 else { return nil }; i += d * w; guard i < 1 << 40 else { return nil }; let t = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias; if d < t { break }; w *= 36 - t; k += 36 }
            let len = out.count + 1; var delta = old == 0 ? i / 700 : (i - old) / 2; delta += delta / len; var j = 0; while delta > 455 { delta /= 35; j += 36 }; bias = j + 36 * delta / (delta + 38)
            n += i / len; i %= len; guard n <= 0x10FFFF, let u = Unicode.Scalar(UInt32(n)) else { return nil }; out.insert(u.value, at: i); i += 1
        }
        return String(String.UnicodeScalarView(out.compactMap(Unicode.Scalar.init)))
    }
    static func oneApart(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b); guard abs(x.count - y.count) <= 1, x != y else { return false }
        var i = 0; while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        if x.count == y.count { return Array(x[(i + 1)...]) == Array(y[(i + 1)...]) || i + 1 < x.count && x[i] == y[i + 1] && x[i + 1] == y[i] && Array(x[(i + 2)...]) == Array(y[(i + 2)...]) }
        return x.count > y.count ? Array(x[(i + 1)...]) == Array(y[i...]) : Array(x[i...]) == Array(y[(i + 1)...])
    }
    /// "paypalsecurelogin": a known name with nothing around it but words that scams use.
    static func onlyBait(around name: String, in own: String) -> Bool {
        let n = skeleton(name); var s = skeleton(own.replacingOccurrences(of: "-", with: "")); guard s != n, let r = s.range(of: n) else { return false }
        s.replaceSubrange(r, with: " "); for w in bait.map(skeleton).sorted(by: { $0.count > $1.count }) { s = s.replacingOccurrences(of: w, with: " ") }
        return s.allSatisfy { $0 == " " }
    }
    static func isNumeric(_ h: String) -> Bool { h.contains(":") || h.range(of: #"^(0x[0-9a-f]+|[0-9]+)(\.(0x[0-9a-f]+|[0-9]+)){0,3}$"#, options: [.regularExpression, .caseInsensitive]) != nil }
    /// Addresses inside a home or office. The phone must never be sent to them by a link being checked.
    static func isPrivate(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: ["[", "]", "."]); if h == "localhost" || !h.contains(".") || [".local", ".localhost", ".internal", ".home", ".lan", ".home.arpa"].contains(where: h.hasSuffix) { return true }
        return isNumeric(h) // no honest short link leads to a bare number, so none is followed
    }

    static func findings(_ url: URL, raw: String? = nil) -> [Finding] {
        var f: [Finding] = []; func add(_ l: Finding.Level, _ t: String) { if !f.contains(where: { $0.text == t }) { f.append(.init(level: l, text: t)) } }
        let text = raw ?? url.absoluteString, coded = plainHost((url.host() ?? "").lowercased()), host = shownLetters(coded.removingPercentEncoding ?? coded).lowercased(), site = site(host), labels = host.split(separator: ".").map(String.init)
        if text.unicodeScalars.contains(where: { $0.properties.isBidiControl || [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD].contains($0.value) }) { add(.danger, "Hidden characters in the link change how it reads.") }
        if isBent(text) { add(.danger, "It uses backslashes to make another site look like the real one. The link really goes to \(site).") }
        if let u = url.user(), !u.isEmpty { add(.danger, "The part before the @ is a disguise. The link really goes to \(site).") }
        if isNumeric(coded) { add(.danger, "It goes to a bare number, not a named site. Real companies don’t do that.") }
        // Dashes, slashes and maths signs that pass for letters or punctuation: "–∞pple.com" reads as "apple.com" at a glance.
        let symbols = host.unicodeScalars.contains(where: { u in !u.isASCII && !Self.nameScalar(u) })
        if symbols { add(.danger, "The name uses symbols made to look like letters or punctuation.") }
        if labels.contains(where: { $0.hasPrefix("xn--") }) { add(.danger, "The name is written in a coded form that hides its real letters.") }
        let foreign = host.unicodeScalars.contains { !$0.isASCII }
        if foreign, labels.contains(where: { l in l.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) && l.unicodeScalars.contains(where: { !$0.isASCII && (0x370...0x58F).contains($0.value) }) }) { add(.danger, "Letters from different alphabets are mixed to look like another name.") }
        else if foreign, !symbols { add(.note, "The name uses letters beyond a to z. That’s normal for many languages, but check it closely.") }
        let own = site.split(separator: ".").first.map(String.init) ?? "", ending = labels.last ?? "", words = Set(labels.dropLast().flatMap { $0.split(separator: "-").map(String.init) })
        for (name, real) in brands where !real.contains(site) {
            let said = name.capitalized
            // "amazon.com.au" is a country's own registration, not amazon.com stuck in front of someone else's.
            let local = labels.count > 2 && ending.count == 2 && !loose.contains(ending) && real.contains { site.hasPrefix($0 + ".") }
            if !local, real.contains(where: { r in host.hasPrefix(r + ".") || host.contains("." + r + ".") }) { add(.danger, "It mentions \(real[0]), but the real site is \(site).") }
            else if own != name, skeleton(own) == skeleton(name) { add(.danger, "“\(own)” is made to look like \(said), whose site is \(real[0]).") }
            else if name.count >= 6, own.count >= 6, oneApart(own, name) { add(.caution, "“\(own)” is one letter away from \(said), whose site is \(real[0]).") }
            else if own == name { add(ending.count == 2 && !loose.contains(ending) ? .note : .caution, "\(said)’s main site is \(real[0]), not \(site).") }
            else if name.count >= 5, onlyBait(around: name, in: own) { add(.danger, "It uses the name \(said), but it belongs to \(site). \(said)’s site is \(real[0]).") }
            else if name.count >= 4 || !words.isDisjoint(with: bait), words.contains(name) || words.contains(where: { skeleton($0) == skeleton(name) }) { add(words.isDisjoint(with: bait) ? .caution : .danger, "It uses the name \(said), but it belongs to \(site). \(said)’s site is \(real[0]).") }
        }
        if anyone.contains(host) { add(.caution, "Anyone can make a page or form at \(host). Don’t type a password, code or card number into one.") }
        if shorteners.contains(site) || shorteners.contains(host) { add(.caution, "This is a short link, so it hides where it goes. See where it leads below.") }
        else if shared.contains(where: { site.hasSuffix("." + $0) }) { add(.caution, "Anyone can make a free page at \(site.split(separator: ".").dropFirst().joined(separator: ".")). A company’s sign-in page wouldn’t be here.") }
        if url.scheme?.lowercased() == "http" { add(.caution, "It isn’t encrypted, so others on the network can read or change the page.") }
        if let p = url.port, ![80, 443].contains(p) { add(.caution, "It uses an unusual door (port \(p)).") }
        if cheap.contains(ending) { add(.note, "Scams often use addresses ending in .\(ending). Many honest sites do too.") }
        if labels.count > 5 { add(.caution, "The address is stretched out to push the real name, \(site), out of view.") }
        if let what = files[url.pathExtension.lowercased()] { add(.danger, "It downloads a file that \(what).") }
        let inner = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).compactMap(\.value).compactMap { v in v.lowercased().hasPrefix("http") ? URL(string: v)?.host() : nil }
        if let n = inner.first(where: { Self.site($0.lowercased()) != site }) { add(.caution, "It may pass you on to another site, \(Self.site(n.lowercased())).") }
        return f.sorted { $0.level > $1.level }
    }

    /// Links like these can be meant for one person or one use, so even looking could use them up.
    static func isPersonal(_ u: URL) -> Bool { u.absoluteString.range(of: #"(reset|verif|unsubscribe|confirm|invite|magic|token|login|activate|auth|[?&=/][A-Za-z0-9_\-]{28,})"#, options: [.regularExpression, .caseInsensitive]) != nil }

    // MARK: Following a short link

    struct Trail: Sendable { var stops: [URL] = []; var title: String?; var ended: String? }
    private final class Halt: NSObject, URLSessionTaskDelegate { func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil } }
    typealias Ask = @Sendable (URLRequest) async throws -> (HTTPURLResponse, Data)
    /// No cookies, no saved logins, no scripts, nothing kept, and never more than 64 KB of a page.
    static let ask: Ask = { r in
        let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil; c.urlCache = nil; c.timeoutIntervalForRequest = 10; c.timeoutIntervalForResource = 15
        let s = URLSession(configuration: c, delegate: Halt(), delegateQueue: nil); defer { s.invalidateAndCancel() }
        let (bytes, a) = try await s.bytes(for: r); guard let h = a as? HTTPURLResponse else { throw VaultError.offline }
        var d = Data(); if r.httpMethod == "GET", h.statusCode == 200, h.mimeType == "text/html" { for try await b in bytes { d.append(b); if d.count >= 65_536 { break } } }
        return (h, d)
    }
    /// Where a page sends people on to by itself, without a redirect a browser would show.
    static func onward(_ page: String, from here: URL) -> URL? {
        guard let tag = try? NSRegularExpression(pattern: #"<meta\b[^>]{0,2000}>"#, options: .caseInsensitive) else { return nil }
        let s = page as NSString
        for m in tag.matches(in: page, range: NSRange(location: 0, length: s.length)).prefix(200) {
            let t = s.substring(with: m.range)
            guard t.range(of: #"http-equiv\s*=\s*["']?refresh\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
                  let u = t.range(of: #"\d\s*[;,]\s*url\s*=\s*["']?[^"'>\s]+"#, options: [.regularExpression, .caseInsensitive]), let eq = t[u].firstIndex(of: "="),
                  let next = URL(string: tidy(t[t.index(after: eq)..<u.upperBound].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))).replacingOccurrences(of: "&amp;", with: "&"), relativeTo: here)?.absoluteURL, next != here else { continue }
            // A page for people without scripts, on the same site, isn't where everyone else ends up.
            let before = s.substring(to: m.range.location), open = before.range(of: "<noscript", options: [.caseInsensitive, .backwards]), shut = before.range(of: "</noscript", options: [.caseInsensitive, .backwards])
            if let open, shut.map({ $0.lowerBound < open.lowerBound }) ?? true, site(next.host() ?? "") == site(here.host() ?? "") { continue }
            return next
        }
        return nil
    }
    static func follow(_ start: URL, ask: Ask = ask) async throws -> Trail {
        var t = Trail(stops: [start]), here = start
        for _ in 0..<10 {
            guard let h = here.host(), !isPrivate(h) else { t.ended = "It leads to an address inside a private network. Foldlatch stopped there."; return t }
            var u = here; if here.scheme?.lowercased() == "http", var c = URLComponents(url: here, resolvingAgainstBaseURL: false) { c.scheme = "https"; if c.port == 80 { c.port = nil }; u = c.url ?? here }
            var r = URLRequest(url: u); r.httpShouldHandleCookies = false; r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
            r.httpMethod = "HEAD"; var (a, d) = try await ask(r)
            if !(300..<400).contains(a.statusCode) { r.httpMethod = "GET"; (a, d) = try await ask(r) }
            guard (300..<400).contains(a.statusCode), let l = a.value(forHTTPHeaderField: "Location") else {
                if a.statusCode >= 400 { t.ended = "The last site answered with an error (\(a.statusCode)). The page may have been taken down." }
                let page = String(decoding: d, as: UTF8.self)
                if a.statusCode == 200, let next = onward(page, from: here) {
                    t.stops.append(next); guard ["http", "https"].contains(next.scheme?.lowercased() ?? "") else { t.ended = "It tries to open another app (\(next.scheme ?? "unknown"))."; return t }
                    here = next; continue
                }
                if a.statusCode == 200, d.count < 8_192, page.range(of: #"\blocation(\.href)?\s*=[^=]|\blocation\.(replace|assign)\s*\("#, options: .regularExpression) != nil { t.ended = "This page may send you on again by itself. Foldlatch doesn’t run a page’s code, so it can’t see where to." }
                if let a = page.range(of: "<title", options: .caseInsensitive), let b = page[a.upperBound...].firstIndex(of: ">"), let c = page.range(of: "</title", options: .caseInsensitive, range: page.index(after: b)..<page.endIndex) { let s = String(page[page.index(after: b)..<c.lowerBound]).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "\n", with: " ").plain(140); if !s.isEmpty { t.title = s } }
                return t
            }
            guard let next = URL(string: l, relativeTo: here)?.absoluteURL else { t.ended = "It sends you to an address that isn’t valid."; return t }
            t.stops.append(next); guard ["http", "https"].contains(next.scheme?.lowercased() ?? "") else { t.ended = "It tries to open another app (\(next.scheme ?? "unknown"))."; return t }
            here = next
        }
        t.ended = "It kept passing from site to site, so Foldlatch stopped."; return t
    }
}
