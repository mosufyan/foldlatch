import Foundation

/// Says in plain words what a QR code would do, before anything is opened.
struct CodeCheck: Sendable {
    var title: String, symbol: String, does: String
    var facts: [(String, String)] = []
    var findings: [Finding] = []
    var url: URL?
    var worst: Finding.Level? { findings.map(\.level).max() }

    private init(_ title: String, _ symbol: String, _ does: String, _ facts: [(String, String)] = [], _ findings: [Finding] = [], url: URL? = nil) {
        self.title = title; self.symbol = symbol; self.does = does; self.facts = facts.compactMap { let v = $0.1.plain(300); return v.isEmpty ? nil : ($0.0, v) }; self.findings = findings.sorted { $0.level > $1.level }; self.url = url
    }
    init(_ text: String) {
        // Windows line endings count as one odd character in Swift, and would hide what a code is.
        let t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines), low = t.lowercased(), c = URLComponents(string: t)
        // Some app links aren't tidy addresses, but the phone still opens them.
        let scheme = c?.scheme?.lowercased() ?? low.range(of: #"^[a-z][a-z0-9+.-]*(?=:\S)"#, options: .regularExpression).map { String(low[$0]) } ?? ""
        func q(_ n: String) -> String { c?.queryItems?.first { $0.name.lowercased() == n }?.value ?? "" }
        let pays = Finding(level: .caution, text: "Scanning a code only ever sends money. Nobody needs you to scan one, or type a PIN, to pay you.")
        if low.hasPrefix("upi:") {
            let mandate = low.contains("mandate"), amount = [q("cu").isEmpty ? "INR" : q("cu"), q("am")].joined(separator: " ")
            self.init("UPI payment", "indianrupeesign.circle", mandate ? "Sets up a repeating payment from your bank account." : "Sends money from your bank account.", [("Pays UPI ID", q("pa")), ("Name they typed", q("pn")), ("Amount", q("am").isEmpty ? "You type it" : amount), ("Note", q("tn")), ("Upper limit", q("amrule").isEmpty ? "" : q("am"))],
                      [pays, .init(level: .caution, text: "The name is whatever the maker typed. Trust only the name your bank app shows before you pay.")] + (mandate ? [.init(level: .danger, text: "This lets someone take money again and again, not once.")] : [])); return
        }
        if low.hasPrefix("000201") {
            let m = Self.tags(t), ok = Self.checksum(t)
            self.init("Shop payment", "creditcard", "Opens a payment to a shop in your bank or wallet app.", [("Shop", m["59"] ?? ""), ("City", m["60"] ?? ""), ("Country", m["58"] ?? ""), ("Amount", m["54"] ?? "You type it")],
                      [pays, .init(level: .caution, text: "On a counter or parking meter, feel for a sticker placed over the real code, and check the name in your bank app.")] + (m["80"] != nil && t.contains("br.gov.bcb.pix") ? [.init(level: .danger, text: "This can set up a repeating payment, not a single one.")] : []) + (ok ? [] : [.init(level: .danger, text: "The code’s own check fails, so it is damaged or was altered.")])); return
        }
        if low.hasPrefix("bcd\n") || low.hasPrefix("bcd\r") {
            let l = t.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init); func at(_ i: Int) -> String { i < l.count ? l[i] : "" }
            self.init("Bank transfer", "building.columns", "Fills in a bank transfer.", [("To", at(5)), ("IBAN", at(6)), ("Amount", at(7)), ("Reference", at(9).isEmpty ? at(10) : at(9))], [pays] + (PaymentTools.isIBAN(at(6)) ? [] : [.init(level: .danger, text: "The account number isn’t valid.")]) + [.init(level: .caution, text: "On an invoice, compare the account with one you’ve paid before. Fake invoices change only this.")]); return
        }
        let coins = ["bitcoincash": "Bitcoin Cash", "ripple": "XRP", "xrpl": "XRP", "xrp": "XRP", "stellar": "Stellar", "web+stellar": "Stellar", "cardano": "Cardano", "web+cardano": "Cardano", "zcash": "Zcash", "dash": "Dash", "bnb": "BNB", "ton": "Toncoin", "nano": "Nano", "tezos": "Tezos", "algorand": "Algorand", "polkadot": "Polkadot", "avalanche": "Avalanche", "usdt": "Tether"]
        if ["bitcoin", "ethereum", "litecoin", "solana", "tron", "monero", "dogecoin", "lightning"].contains(scheme) || coins[scheme] != nil {
            self.init("Crypto payment", "bitcoinsign.circle", "Sends \(coins[scheme] ?? scheme.capitalized) to the address below.", [("Address", String((c?.path ?? "").prefix(80))), ("Amount", q("amount").isEmpty ? q("value") : q("amount")), ("Label", q("label")), ("Message", q("message"))], [.init(level: .danger, text: "Crypto payments can’t be undone or refunded. No bank, police force, tax office or shop asks for them by QR code."), pays] + (low.contains("approve") ? [.init(level: .danger, text: "It asks for permission to spend from your wallet later.")] : [])); return
        }
        if low.hasPrefix("wifi:") {
            let w = Self.pairs(String(t.dropFirst(5))), open = (w["T"] ?? "nopass").lowercased() == "nopass", old = w["T"]?.uppercased() == "WEP"
            self.init("Wi-Fi network", "wifi", "Joins a Wi-Fi network.", [("Network", w["S"] ?? ""), ("Password", w["P"] ?? ""), ("Security", open ? "None" : w["T"] ?? ""), ("Hidden", w["H"]?.lowercased() == "true" ? "Yes" : "")],
                      [.init(level: .caution, text: "Whoever runs the network can see which sites you visit. Join only if you trust the place, not just the sign.")] + (open || old ? [.init(level: .caution, text: "The network has \(open ? "no" : "very weak") protection.")] : [])); return
        }
        if CodeSetup.schemes.contains(scheme) || scheme == "otpauth-migration" {
            self.init("Two-factor setup", "timer", "Holds the secret behind your sign-in codes.", CodeSetup(t).map { [("From", $0.issuer), ("Account", $0.account)] } ?? [], [.init(level: .caution, text: "Never show this code to anyone. Whoever scans it can make your sign-in codes. To keep it, use Records, Two-factor codes.")]); return
        }
        let device = "This signs in someone else’s screen with your account. If anyone sent it to you, or it’s on a site promising a vote, a prize or a video, they get your chats."
        if low.hasPrefix("tg://login") || low.hasPrefix("tg:login") || low.hasPrefix("2@") || (c?.host == "discord.com" && c?.path.hasPrefix("/ra/") == true) || low.hasPrefix("sgnl://linkdevice") {
            self.init("Signs in another device", "rectangle.portrait.and.arrow.right", "Links a computer or phone to your \(low.hasPrefix("tg") ? "Telegram" : low.hasPrefix("2@") ? "WhatsApp" : low.hasPrefix("sgnl") ? "Signal" : "Discord") account.", [], [.init(level: .danger, text: device)]); return
        }
        if low.hasPrefix("fido:/") { self.init("Passkey sign-in", "person.badge.key", "Uses a passkey on this phone to sign in on another screen.", [], [.init(level: .danger, text: "Scan this only if you started the sign-in yourself, on a screen in front of you.")]); return }
        if low.hasPrefix("lpa:1$") { let p = t.split(separator: "$").map(String.init); self.init("eSIM", "simcard", "Adds a phone plan to this phone.", [("From", p.count > 1 ? p[1] : "")], [.init(level: .caution, text: "Use only a code from your phone company or a travel plan you bought. Nobody else needs you to scan one.")]); return }
        if low.hasPrefix("mt:") || low.hasPrefix("x-hm://") { self.init("Smart home device", "homekit", "Adds a device to your home.", [], [.init(level: .note, text: "Keep this code private. It lets someone add the device to their own home.")]); return }
        if scheme == "tel" || scheme == "telprompt" || scheme == "facetime" || scheme == "facetime-audio" {
            let n = String(t.dropFirst(scheme.count + 1)).removingPercentEncoding ?? "", odd = n.contains("*") || n.contains("#")
            self.init("Phone call", "phone", "Calls a number.", [("Number", n)], [odd ? .init(level: .danger, text: "This is a command to your phone company, not a phone number. Codes like this can send your calls, and your sign-in codes, to someone else.") : .init(level: .caution, text: "Calls can be costly, and the person who answers may not be who they say. Look the number up yourself.")]); return
        }
        if ["sms", "smsto", "mms", "mmsto"].contains(scheme) {
            let rest = String(t.dropFirst(scheme.count + 1)), p = rest.split(separator: ":", maxSplits: 1).map(String.init), to = (p.first ?? "").split(separator: "?").first.map(String.init) ?? ""
            self.init("Text message", "message", "Writes a text for you to send.", [("To", to), ("Message", p.count == 2 ? p[1] : (q("body").isEmpty ? (rest.components(separatedBy: "body=").dropFirst().first ?? "") : q("body")).removingPercentEncoding ?? "")], [.init(level: .caution, text: "Sending can cost money, sign you up to a service, or prove your number is in use.")]); return
        }
        if scheme == "mailto" || low.hasPrefix("matmsg:") { let m = Self.pairs(String(t.dropFirst(7))); self.init("Email", "envelope", "Writes an email for you to send.", [("To", scheme == "mailto" ? c?.path ?? "" : m["TO"] ?? ""), ("Subject", scheme == "mailto" ? q("subject") : m["SUB"] ?? "")], [.init(level: .note, text: "Sending it tells them your address.")]); return }
        if low.hasPrefix("begin:vcard") || low.hasPrefix("mecard:") { self.init("Contact card", "person.crop.rectangle", "Adds someone to your contacts.", t.split(whereSeparator: \.isNewline).compactMap { l in let p = l.split(separator: ":", maxSplits: 1).map(String.init); guard p.count == 2 else { return nil }; let k = p[0].uppercased(); return k == "FN" ? ("Name", p[1]) : k.hasPrefix("TEL") ? ("Phone", p[1]) : k.hasPrefix("EMAIL") ? ("Email", p[1]) : k.hasPrefix("URL") ? ("Website", p[1]) : nil }, [.init(level: .note, text: "Anyone can write any name on a card.")]); look(in: t); return }
        if low.hasPrefix("begin:vcalendar") || low.hasPrefix("begin:vevent") {
            let facts = t.split(whereSeparator: \.isNewline).compactMap { l -> (String, String)? in
                let p = l.split(separator: ":", maxSplits: 1).map(String.init); guard p.count == 2 else { return nil }
                let names = [("SUMMARY", "Event"), ("LOCATION", "Place"), ("DTSTART", "Starts"), ("DESCRIPTION", "Note")]; return names.first { p[0].uppercased().hasPrefix($0.0) }.map { ($0.1, p[1]) }
            }
            self.init("Calendar event", "calendar", "Adds an event to your calendar.", facts, MessageCheck.findings(t) + [.init(level: .note, text: "Events can carry links and phone numbers from strangers.")]); look(in: t); return
        }
        if scheme == "itms-services" || low.contains(".mobileconfig") { self.init("Installs something", "square.and.arrow.down", "Installs an app or settings from outside the App Store.", [("Address", String(t.prefix(300)))], [.init(level: .danger, text: "This can put a fake app on your phone, or let someone watch your traffic. Continue only if your workplace gave it to you in person.")]); return }
        if let u = LinkCheck.address(t), scheme == "http" || scheme == "https" || scheme.isEmpty || t.contains("."), !t.contains(" ") {
            let h = LinkCheck.shownLetters((u.host(percentEncoded: false) ?? "").lowercased())
            self.init("Website", "globe", "Opens a page on \(LinkCheck.site(h)).", [("Real site", LinkCheck.site(h)), ("Full address", String(u.absoluteString.prefix(300)))], LinkCheck.findings(u, raw: t), url: u); return
        }
        if ["javascript", "data", "file", "vbscript"].contains(scheme) || low.filter({ !$0.isWhitespace }).hasPrefix("javascript:") { self.init("Hidden program", "exclamationmark.octagon", "Tries to run code instead of opening a site.", [], [.init(level: .danger, text: "There’s no honest reason for this in a code or link.")]); return }
        if !scheme.isEmpty, t.contains(":/") { self.init("Opens another app", "app.badge", "Asks an app on your phone to do something.", [("App link", scheme), ("Full text", String(t.prefix(300)))], [.init(level: .caution, text: "Foldlatch doesn’t know this kind of link. Open it only if you expected it.")]); return }
        if !scheme.isEmpty, !scheme.contains("."), !t.contains(where: \.isWhitespace), t.count > scheme.count + 1 { self.init("May open an app", "app.badge", "If an app on this phone knows “\(scheme.plain(40))” links, it opens and gets the text below.", [("Full text", String(t.prefix(300)))], [.init(level: .caution, text: "Foldlatch doesn’t know this kind of link. Open it only if you expected it.")]); return }
        self.init("Plain text", "text.alignleft", "Only holds text. It opens nothing.", [("Text", t)], MessageCheck.findings(t)); look(in: t)
        if url != nil { title = "Text with a link"; does = "Holds text and a link. Check the link before you tap it." }
    }
    /// Checks links inside cards, events and text, which would otherwise pass unseen.
    private mutating func look(in t: String) {
        let l = MessageCheck.links(t); url = l.first
        for f in l.flatMap({ LinkCheck.findings($0) }) where !findings.contains(where: { $0.text == f.text }) { findings.append(f) }
        findings.sort { $0.level > $1.level }
        for u in l.prefix(3) { facts.append(("Link goes to", LinkCheck.site(LinkCheck.shownLetters((u.host(percentEncoded: false) ?? "").lowercased())))) }
    }
    /// Payment codes are lists of: two-digit tag, two-digit length, value.
    static func tags(_ s: String) -> [String: String] {
        var out: [String: String] = [:], c = Array(s)[...]
        while c.count >= 4 { let tag = String(c.prefix(2)); guard let n = Int(String(c.dropFirst(2).prefix(2))), n >= 0, c.count >= 4 + n else { break }; out[tag] = String(c.dropFirst(4).prefix(n)); c = c.dropFirst(4 + n) }
        return out
    }
    static func checksum(_ s: String) -> Bool {
        guard s.count > 8, s.dropLast(4).hasSuffix("6304"), let want = UInt16(s.suffix(4), radix: 16) else { return false }
        var crc: UInt16 = 0xFFFF; for b in s.dropLast(4).utf8 { crc ^= UInt16(b) << 8; for _ in 0..<8 { crc = crc & 0x8000 != 0 ? crc << 1 ^ 0x1021 : crc << 1 } }
        return crc == want
    }
    /// "S:my\;home;T:WPA;;" with backslashes protecting ; : , and \
    static func pairs(_ s: String) -> [String: String] {
        var parts = [""], skip = false; for ch in s { if skip { parts[parts.count - 1] += "\\" + String(ch); skip = false } else if ch == "\\" { skip = true } else if ch == ";" { parts.append("") } else { parts[parts.count - 1].append(ch) } }
        return parts.reduce(into: [:]) { r, p in guard let i = p.firstIndex(of: ":") else { return }; var v = "", e = false; for ch in p[p.index(after: i)...] { if !e, ch == "\\" { e = true } else { v.append(ch); e = false } }; r[p[..<i].uppercased()] = v }
    }
}

/// Looks for the patterns scam messages share. Runs on the phone; the message goes nowhere.
enum MessageCheck {
    private static let rules: [(Finding.Level, String, [String])] = [
        (.danger, "It asks for a code or PIN. No bank, company or police officer ever needs yours.", [#"(?<!\b(do not|don.t|dont|never|not)\b[^.,;:!?]{0,24})\b(send|share|tell|give|forward|read|confirm|reply with)\b.{0,40}\b(otp|pin|code|cvv|password|passcode)\b"#, #"\b(otp|verification code|security code)\b.{0,30}\b(sent to you|by mistake|to me)\b"#]),
        (.danger, "It asks for payment in gift cards or crypto. Those can’t be traced or refunded, which is why scammers want them.", [#"\b(gift ?cards?|itunes card|steam card|google play card|bitcoin|btc|usdt|crypto(currency)?|western union|moneygram)\b.{0,80}\b(pay|send|buy|deposit|transfer|purchase|scratch|numbers?)\b"#, #"\b(pay|send|buy|deposit|transfer|purchase)\b.{0,60}\b(gift ?cards?|bitcoin|btc|usdt|crypto(currency)?|western union|moneygram)\b"#]),
        (.danger, "It asks you to install an app that lets them control your screen.", [#"\b(anydesk|teamviewer|quicksupport|ultraviewer|rustdesk|airdroid|screen ?share|remote access)\b"#]),
        (.danger, "It asks for your wallet’s secret words. Anyone who has them takes everything.", [#"\b(seed|recovery|secret|mnemonic)[ -](phrase|words?)\b"#]),
        (.danger, "It says to move your money to keep it safe. Banks never ask for that.", [#"\b(safe|secure|holding) account\b"#, #"\b(move|transfer) (your|the) (money|funds|savings)\b"#]),
        (.danger, "It tells you to keep this secret. That’s how scammers stop someone from helping you.", [#"\b(don.?t|do not|never) (tell|inform|mention)\b.{0,30}\b(anyone|anybody|bank|family|husband|wife|police)\b"#, #"\bkeep (this|it) (secret|confidential|between us)\b"#]),
        (.caution, "It threatens you with arrest, a fine or a closed account.", [#"\b(arrest(ed)?|warrant|legal action|lawsuit|prosecut\w+|digital arrest|customs|court)\b"#, #"\b(account|card|number|sim|service|access)\b.{0,30}\b(suspend\w*|block\w*|clos\w*|lock\w*|deactivat\w*|restrict\w*|terminat\w*|expir\w*|disconnect\w*)\b"#]),
        (.caution, "It rushes you. Real problems can wait while you check.", [#"\b(urgent(ly)?|immediately|right away|act now|asap|final (notice|warning|reminder)|last chance|within \d+ ?(min\w*|hours?|hrs?|days?)|expires? (today|soon|tonight))\b"#]),
        (.caution, "It’s about a parcel or a small fee, one of the most common tricks.", [#"\b(parcel|package|delivery|shipment|courier|redelivery|toll|parking (fee|charge))\b.{0,80}\b(fee|pay|unpaid|address|reschedul\w*|failed|held|unable|overdue|confirm)\b"#]),
        (.caution, "It offers money, a prize or a refund you didn’t ask for.", [#"\b(won|winner|prize|lottery|jackpot|cashback|refund|inheritance|compensation|free (gift|iphone|money)|grant)\b"#]),
        (.caution, "It offers easy work or fast profit. Real employers and investments don’t arrive by text.", [#"\b(part.?time|work from home|remote) (job|work)\b"#, #"\b(earn|make|income)\b.{0,25}([$€£₹]|\d).{0,20}\b(day|daily|week|hour)\b"#, #"\b(guaranteed|double your) (returns?|profits?|money)\b"#, #"\b(like|review|rate) (videos?|hotels?|products?)\b.{0,40}\b(earn|paid|money)\b"#]),
        (.caution, "It says someone close to you has a new number. Call the number you already have.", [#"\b(mum|mom|dad|grandma|grandpa)\b.{0,60}\b(new (number|phone)|lost my phone|broke\w* my phone|different number)\b"#, #"\bthis is my new (number|phone)\b"#]),
        (.caution, "It asks you to confirm personal or card details.", [#"\b(verify|confirm|update|validate)\b.{0,30}\b(account|identity|details|information|card|kyc|payment|billing|bank)\b"#, #"\bkyc\b"#])]
    static func findings(_ text: String) -> [Finding] {
        // Every kind of line break and space counts as one space, and letters nobody can see don't count at all, so neither can split a phrase.
        let seen = String(String.UnicodeScalarView(text.prefix(20_000).unicodeScalars.filter { ![0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD].contains($0.value) }))
        let t = seen.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        let bent = LinkCheck.isBent(seen) ? [Finding(level: .danger, text: "A link in it uses backslashes to make another site look like the real one.")] : []
        return (bent + rules.filter { r in r.2.contains { t.range(of: $0, options: .regularExpression) != nil } }.map { .init(level: $0.0, text: $0.1) }).sorted { $0.level > $1.level }
    }
    /// Links written with backslashes, put the way a browser would read them, so they are found too.
    private static func straight(_ s: String) -> String {
        guard LinkCheck.isBent(s), let r = try? NSRegularExpression(pattern: #"\bhttps?:\S+"#, options: .caseInsensitive) else { return s }
        let out = NSMutableString(string: s); for m in r.matches(in: s, range: NSRange(location: 0, length: out.length)).reversed() { out.replaceCharacters(in: m.range, with: LinkCheck.tidy((s as NSString).substring(with: m.range))) }
        return out as String
    }
    static func links(_ text: String) -> [URL] {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }; let s = straight(String(text.prefix(20_000))); var seen = Set<URL>()
        return d.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap(\.url).filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && seen.insert($0).inserted }.prefix(20).map { $0 }
    }
}
