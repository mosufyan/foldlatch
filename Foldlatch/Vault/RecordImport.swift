import Compression
import Foundation

/// Reads files exported by other password apps. Everything happens on the phone.
enum RecordImport {
    static let maxBytes = 64 << 20, maxTable = 8 << 20, maxRecords = 20_000
    static func read(_ data: Data) throws -> [PrivateRecord] { try open(data).map(finished) }
    /// A file rarely says when a password was last changed. Then it counts as old, so a breach is shown rather than missed.
    private static func finished(_ r: PrivateRecord) -> PrivateRecord {
        var r = r; r.dateCard()
        r.passwordChanged = r.mainPassword == nil ? nil : min(r.passwordChanged ?? r.history?.map(\.date).max() ?? .distantPast, .now)
        return r
    }
    private static func open(_ data: Data) throws -> [PrivateRecord] {
        guard data.count <= maxBytes else { throw VaultError.unsupported }
        if data.starts(with: [0x50, 0x4b]) { return try onePassword(Zip.file("export.data", in: data)) }
        if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return try bitwarden(o) }
        guard data.count <= maxTable else { throw VaultError.unsupported }
        guard let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw VaultError.unsupported }
        let rows = csv(t); guard rows.count <= maxRecords else { throw VaultError.unsupported }
        return try table(rows)
    }

    // MARK: CSV

    static func csv(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        let s = Array((text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")); var i = 0
        while i < s.count {
            let c = s[i]
            if quoted { if c == "\"" { if i + 1 < s.count, s[i + 1] == "\"" { cell.append(c); i += 1 } else { quoted = false } } else { cell.append(c) } }
            else if c == "\"" { quoted = true } else if c == "," { row.append(cell); cell = "" }
            else if c == "\n" { row.append(cell); cell = ""; if row != [""] { rows.append(row) }; row = [] } else { cell.append(c) }
            i += 1
        }
        row.append(cell); if row != [""] { rows.append(row) }
        return rows
    }
    /// Columns that describe the export itself, not anything a person keeps.
    private static let housekeeping: Set<String> = ["type", "reprompt", "guid", "formactionorigin", "timecreated", "timelastused", "timepasswordchanged", "createtime", "modifytime", "autofillurls"]
    /// People delete the file afterwards, so a column this doesn't know is kept as a hidden detail, never dropped.
    static func table(_ rows: [[String]]) throws -> [PrivateRecord] {
        guard let names = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces) }) else { throw VaultError.unsupported }
        let head = names.map { $0.lowercased() }; var known = Set(head.indices.filter { housekeeping.contains(head[$0]) })
        func col(_ names: String...) -> Int? { let i = names.lazy.compactMap { head.firstIndex(of: $0) }.first; if let i { known.insert(i) }; return i }
        let title = col("title", "name"), url = col("url", "login_uri", "website"), more = col("additional_urls"), user = col("username", "login_username"), email = col("email"), pass = col("password", "login_password"), code = col("otpauth", "login_totp", "totp", "otpurl", "otpsecret")
        let notes = col("notes", "note", "extra"), tags = col("tags", "folder", "collections", "grouping", "category", "vault"), fav = col("favorite", "fav"), arch = col("archived"), fields = col("fields"), changed = head.firstIndex(of: "timepasswordchanged")
        let card = col("cardnumber"), holder = col("cardholdername"), cvc = col("cvc"), pin = col("pin"), ends = col("expirydate")
        guard pass != nil, title != nil || url != nil else { throw VaultError.unsupported }
        return rows.dropFirst().compactMap { r in
            func v(_ i: Int?) -> String { i.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }
            func yes(_ i: Int?) -> Bool { ["1", "true", "yes"].contains(v(i).lowercased()) }
            // LastPass gives every secure note this address.
            let sites = v(url).lowercased().hasSuffix("://sn") ? [] : addresses(v(url)) + addresses(v(more)), who = v(user).isEmpty ? v(email) : v(user)
            var l: PrivateRecord, extra: [(String, String)] = []
            if !v(card).isEmpty {
                l = .blank(.card); l.title = v(title); l.set("Name on card", v(holder)); l.set("Number", v(card)); l.set("Security code", v(cvc)); l.set("PIN", v(pin)); l.set("Expires", v(ends)); l.set("Notes", v(notes))
                extra = [("Website", sites.joined(separator: ", ")), ("Username", who), ("Password", v(pass)), ("One-time code", v(code))]
            } else {
                if sites.isEmpty, who.isEmpty, v(pass).isEmpty, v(code).isEmpty { l = .blank(.note); l.title = v(title); l.set("Note", v(notes)) } else { l = login(v(title), sites, who, v(pass), v(code), v(notes)) }
                extra = [("Name on card", v(holder)), ("Security code", v(cvc)), ("PIN", v(pin)), ("Expires", v(ends))]
            }
            if v(email) != who { extra.append(("Email", v(email))) }
            for i in r.indices where !known.contains(i) { extra.append((i < names.count && !names[i].isEmpty ? words(names[i].replacingOccurrences(of: "_", with: " ")) : "Detail", r[i])) }
            l.fields += (details(v(fields)) + extra).filter { !$0.1.isEmpty }.map { .init(label: $0.0, value: $0.1, secret: true) }
            l.favorite = yes(fav) ? true : nil; l.archived = yes(arch) ? true : nil
            if let ms = Double(v(changed)), ms > 0 { l.passwordChanged = Date(timeIntervalSince1970: ms / 1000) }
            let t = v(tags).split(whereSeparator: { ",;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; l.tags = t.isEmpty ? nil : t
            return l.title.isEmpty && l.fields.allSatisfy(\.value.isEmpty) ? nil : l
        }
    }
    /// One cell can hold several addresses: a list in brackets, or with commas between. A comma inside an address stays.
    private static func addresses(_ s: String) -> [String] {
        if s.hasPrefix("["), let a = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String] { return a.filter { !$0.isEmpty } }
        var out: [String] = []
        for p in s.split(separator: ",") { let t = p.trimmingCharacters(in: .whitespaces)
            if out.isEmpty || t.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil || (!out.last!.contains("/") && AutoFillBox.host(t) != nil) { out.append(t) } else { out[out.count - 1] += "," + p }
        }
        return out.filter { !$0.isEmpty }
    }
    /// Bitwarden's own details, one to a line as "name: value". A line without a name belongs to the value above it.
    private static func details(_ s: String) -> [(String, String)] {
        var out: [(String, String)] = []
        for l in s.components(separatedBy: "\n") where !l.isEmpty {
            if let c = l.range(of: ": ", options: .backwards) { out.append((l[..<c.lowerBound].isEmpty ? "Detail" : String(l[..<c.lowerBound]), String(l[c.upperBound...]))) }
            else if out.isEmpty { out.append(("Detail", l)) } else { out[out.count - 1].1 += "\n" + l }
        }
        return out
    }
    /// "2024-01-01T00:00:00.000Z", with or without the thousandths.
    private static func moment(_ s: String) -> Date? { try? Date(s.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression), strategy: .iso8601) }
    private static func login(_ title: String, _ urls: [String], _ user: String, _ pass: String, _ code: String, _ notes: String) -> PrivateRecord {
        var r = PrivateRecord.blank(.login); let u = urls.filter { !$0.isEmpty }
        r.title = title.isEmpty ? u.first.flatMap(PrivateRecord.host) ?? "" : title
        r.set("Website", u.first ?? ""); r.set("Username", user); r.set("Password", pass); r.set("One-time code", code); r.set("Notes", notes)
        for x in u.dropFirst() { r.fields.append(.init(label: "Website", value: x, style: .url)) }
        return r
    }

    // MARK: Bitwarden

    static func bitwarden(_ o: [String: Any]) throws -> [PrivateRecord] {
        guard o["encrypted"] as? Bool != true else { throw VaultError.lockedExport }
        guard let items = o["items"] as? [[String: Any]] else { throw VaultError.unsupported }
        let folders = Dictionary(((o["folders"] as? [[String: Any]]) ?? []).compactMap { f in (f["id"] as? String).flatMap { i in (f["name"] as? String).map { (i, $0) } } }, uniquingKeysWith: { a, _ in a })
        return items.map { i in
            func s(_ d: [String: Any]?, _ k: String) -> String { if let v = d?[k] as? String { return v }; return (d?[k] as? NSNumber)?.stringValue ?? "" }
            let name = s(i, "name"), notes = s(i, "notes"); var r: PrivateRecord
            func rest(_ d: [String: Any]?, _ used: [String]) { for (k, v) in (d ?? [:]).sorted(by: { $0.key < $1.key }) where !used.contains(k) { if let t = v as? String, !t.isEmpty { r.fields.append(.init(label: words(k), value: t, secret: ["ssn", "passportNumber", "licenseNumber"].contains(k))) } } }
            switch i["type"] as? Int {
            case 2: r = .blank(.note); r.set("Note", notes)
            case 3: let c = i["card"] as? [String: Any]; r = .blank(.card); r.set("Name on card", s(c, "cardholderName")); r.set("Number", s(c, "number")); r.set("Security code", s(c, "code")); let m = s(c, "expMonth"), y = s(c, "expYear"); r.set("Expires", m.isEmpty && y.isEmpty ? "" : "\(m)/\(y)")
            case 4: let c = i["identity"] as? [String: Any]; r = .blank(.identity); r.set("Full name", ["title", "firstName", "middleName", "lastName"].map { s(c, $0) }.filter { !$0.isEmpty }.joined(separator: " ")); rest(c, ["title", "firstName", "middleName", "lastName"])
            case 5: let c = i["sshKey"] as? [String: Any]; r = .blank(.sshKey); r.set("Private key", s(c, "privateKey")); r.set("Public key", s(c, "publicKey"))
            case 1: let l = i["login"] as? [String: Any]; r = login(name, ((l?["uris"] as? [[String: Any]]) ?? []).map { s($0, "uri") }, s(l, "username"), s(l, "password"), s(l, "totp"), notes)
            default: r = .blank(.note); r.set("Note", notes); rest(i.values.compactMap { $0 as? [String: Any] }.first, [])
            }
            r.title = r.title.isEmpty ? name : r.title; if r.kind != .login, r.kind != .note { r.set("Notes", notes) }
            for f in (i["fields"] as? [[String: Any]]) ?? [] where !s(f, "value").isEmpty { r.fields.append(.init(label: s(f, "name"), value: s(f, "value"), secret: f["type"] as? Int == 1)) }
            r.history = ((i["passwordHistory"] as? [[String: Any]]) ?? []).compactMap { h in let p = s(h, "password"); return p.isEmpty ? nil : .init(label: "Password", value: p, date: moment(s(h, "lastUsedDate")) ?? .now) }.nonEmpty
            // A password that was never changed is as old as the login.
            r.passwordChanged = moment(s(i["login"] as? [String: Any], "passwordRevisionDate")) ?? r.history?.map(\.date).max() ?? moment(s(i, "creationDate"))
            r.favorite = i["favorite"] as? Bool == true ? true : nil; r.tags = (i["folderId"] as? String).flatMap { folders[$0] }.map { [$0] }
            return r
        }
    }
    private static func words(_ k: String) -> String { k.replacingOccurrences(of: "([a-z])([A-Z0-9])", with: "$1 $2", options: .regularExpression).lowercased().capitalizedFirst }

    // MARK: 1Password (.1pux)

    /// 1Password's names for what is on a card, and ours, which filling in and the drawn card look for.
    private static let cardWords = ["cardholder": "Name on card", "cardholder name": "Name on card", "ccnum": "Number", "number": "Number", "cvv": "Security code", "verification number": "Security code", "expiry": "Expires", "expiry date": "Expires", "pin": "PIN"]
    static func onePassword(_ data: Data) throws -> [PrivateRecord] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let accounts = o["accounts"] as? [[String: Any]] else { throw VaultError.unsupported }
        let kinds: [String: PrivateRecord.Kind] = ["001": .login, "005": .login, "002": .card, "003": .note, "004": .identity, "100": .license, "101": .bank, "102": .database, "103": .identity, "104": .identity, "105": .membership, "106": .identity, "107": .membership, "108": .identity, "109": .wifi, "110": .server, "111": .login, "112": .apiKey, "114": .sshKey]
        return accounts.flatMap { ($0["vaults"] as? [[String: Any]]) ?? [] }.flatMap { ($0["items"] as? [[String: Any]]) ?? [] }.map { i in
            let i = (i["item"] as? [String: Any]) ?? i, over = (i["overview"] as? [String: Any]) ?? [:], d = (i["details"] as? [String: Any]) ?? [:], kind = kinds[i["categoryUuid"] as? String ?? ""] ?? .note
            var r = PrivateRecord(kind: kind, title: over["title"] as? String ?? "", fields: [])
            if kind == .login {
                func f(_ n: String) -> String { ((d["loginFields"] as? [[String: Any]]) ?? []).first { $0["designation"] as? String == n }?["value"] as? String ?? "" }
                let urls = ((over["urls"] as? [[String: Any]]) ?? []).compactMap { $0["url"] as? String }
                r = login(r.title, urls.isEmpty ? [over["url"] as? String ?? ""] : urls, f("username"), f("password").isEmpty ? d["password"] as? String ?? "" : f("password"), "", "")
            }
            for sec in (d["sections"] as? [[String: Any]]) ?? [] { for f in (sec["fields"] as? [[String: Any]]) ?? [] {
                guard let (type, raw) = (f["value"] as? [String: Any])?.first else { continue }
                let value: String = switch type {
                case "date": (raw as? Double).map { Date(timeIntervalSince1970: $0).formatted(.iso8601.year().month().day()) } ?? ""
                case "monthYear": (raw as? Int).map { String(format: "%02d/%d", $0 % 100, $0 / 100) } ?? ""
                case "address": ((raw as? [String: Any]) ?? [:]).sorted { $0.key < $1.key }.compactMap { $0.value as? String }.filter { !$0.isEmpty }.joined(separator: ", ")
                case "email": raw as? String ?? (raw as? [String: Any])?["email_address"] as? String ?? ""
                case "sshKey": (raw as? [String: Any])?["privateKey"] as? String ?? ""
                default: raw as? String ?? (raw as? NSNumber)?.stringValue ?? "" }
                guard !value.isEmpty else { continue }
                if type == "totp", kind == .login { r.set("One-time code", value); continue }
                let named = (f["title"] as? String).flatMap { $0.isEmpty ? nil : $0.capitalizedFirst } ?? "Detail"
                r.fields.append(.init(label: kind == .card ? cardWords[f["id"] as? String ?? ""] ?? cardWords[named.lowercased()] ?? named : named, value: value, secret: ["concealed", "totp", "creditCardNumber", "sshKey"].contains(type), style: type == "totp" ? .code : type == "url" ? .url : type == "sshKey" ? .long : nil))
            } }
            if let n = d["notesPlain"] as? String, !n.isEmpty { if r.kind == .login { r.set("Notes", n) } else { r.fields.append(.init(label: r.kind == .note ? "Note" : "Notes", value: n, style: .long)) } }
            r.history = ((d["passwordHistory"] as? [[String: Any]]) ?? []).compactMap { h in (h["value"] as? String).map { .init(label: "Password", value: $0, date: Date(timeIntervalSince1970: h["time"] as? Double ?? 0)) } }.nonEmpty
            r.passwordChanged = r.history?.map(\.date).max() ?? (i["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            r.tags = (over["tags"] as? [String])?.nonEmpty; r.favorite = (i["favIndex"] as? Int ?? 0) > 0 ? true : nil; r.archived = i["state"] as? String == "archived" ? true : nil
            return r
        }
    }
}

/// Just enough of the ZIP format to read one named file, with every length checked.
enum Zip {
    static func file(_ name: String, in d: Data) throws -> Data {
        let d = Data(d)
        func u16(_ o: Int) throws -> Int { guard o >= 0, o + 2 <= d.count else { throw VaultError.damaged }; return Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) throws -> Int { try u16(o) | u16(o + 2) << 16 }
        guard d.count > 22, let end = (max(0, d.count - 65_557)...(d.count - 22)).reversed().first(where: { d[$0] == 0x50 && d[$0 + 1] == 0x4b && d[$0 + 2] == 5 && d[$0 + 3] == 6 }) else { throw VaultError.damaged }
        var at = try u32(end + 16)
        for _ in 0..<(try u16(end + 10)) {
            guard try u32(at) == 0x0201_4b50 else { throw VaultError.damaged }
            let method = try u16(at + 10), packed = try u32(at + 20), size = try u32(at + 24), n = try u16(at + 28), skip = try u16(at + 30) + u16(at + 32), head = try u32(at + 42)
            guard at + 46 + n <= d.count else { throw VaultError.damaged }
            if String(data: d[(at + 46)..<(at + 46 + n)], encoding: .utf8) == name {
                let from = try head + 30 + u16(head + 26) + u16(head + 28)
                guard try u32(head) == 0x0403_4b50, from + packed <= d.count, size <= RecordImport.maxBytes else { throw VaultError.damaged }
                let body = Data(d[from..<(from + packed)])
                if method == 0 { return body }
                guard method == 8, size > 0, !body.isEmpty else { throw VaultError.unsupported }
                var out = Data(count: size)
                let got = out.withUnsafeMutableBytes { o in body.withUnsafeBytes { compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size, $0.bindMemory(to: UInt8.self).baseAddress!, packed, nil, COMPRESSION_ZLIB) } }
                guard got == size else { throw VaultError.damaged }
                return out
            }
            at += 46 + n + skip
        }
        throw VaultError.unsupported
    }
}

extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }
extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
