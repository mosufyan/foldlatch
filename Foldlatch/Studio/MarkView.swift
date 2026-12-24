import SwiftUI
import Vision
import UniformTypeIdentifiers

/// Writes who a copy is for right across it, so a copy of a passport sent for one reason is awkward to use for another.
struct CopyMark: Equatable, Sendable {
    var purpose = "", date = Date.now, grey = true
    /// How strong and how close together the lines are, from faint and sparse to bold and dense.
    var strength = 1.0, density = 1.0
    /// A short code of its own for each copy, so a copy that turns up somewhere can be traced to who it was sent to.
    var reference: String?
    /// Boxes to cover solidly before marking, from the bottom left as shares of the picture: long numbers and the face photo.
    var covers: [CGRect] = []
    var line: String { let p = purpose.trimmingCharacters(in: .whitespacesAndNewlines); return (p.isEmpty ? "Copy" : "Only for \(p)") + ", " + date.formatted(date: .abbreviated, time: .omitted) + (reference.map { ", ref \($0)" } ?? "") }
    static func newReference() -> String { String((0..<6).map { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement()! }) }

    /// Long numbers, all but their last four digits, and faces, found on the phone.
    static func sensitive(in i: CGImage, numbers: Bool, faces: Bool) -> [CGRect] {
        var out: [CGRect] = []
        if numbers {
            let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; try? VNImageRequestHandler(cgImage: i).perform([r])
            let run = try? NSRegularExpression(pattern: #"(?:[A-Za-z]{0,3}\d[\d \-./]{4,}\d)"#)
            for o in r.results ?? [] { guard let c = o.topCandidates(1).first else { continue }; let s = c.string as NSString
                run?.enumerateMatches(in: c.string, range: NSRange(location: 0, length: s.length)) { m, _, _ in
                    guard let m, m.range.length > 0 else { return }
                    var digits = 0, end = m.range.location + m.range.length
                    while end > m.range.location, digits < 4 { end -= 1; if CharacterSet.decimalDigits.contains(s.substring(with: NSRange(location: end, length: 1)).unicodeScalars.first!) { digits += 1 } }
                    let total = s.substring(with: m.range).filter(\.isNumber).count; guard total >= 6 else { return }
                    let hide = NSRange(location: m.range.location, length: end - m.range.location)
                    if hide.length > 0, let range = Range(hide, in: c.string), let b = try? c.boundingBox(for: range)?.boundingBox { out.append(b.insetBy(dx: -0.004, dy: -0.006)) }
                } }
        }
        if faces {
            let f = VNDetectFaceRectanglesRequest(); try? VNImageRequestHandler(cgImage: i).perform([f])
            for o in f.results ?? [] { out.append(o.boundingBox.insetBy(dx: -o.boundingBox.width * 0.25, dy: -o.boundingBox.height * 0.3)) }
        }
        return out
    }

    /// The words cross the whole sheet at a slant. Each line sits at its own place and strength, which makes them hard to lift off as one pattern.
    /// `seed` keeps the preview and the saved copy the same.
    func draw(on image: CGImage, seed: UInt64) -> CGImage? {
        let w = image.width, h = image.height, size = CGFloat(max(w, h)) / 34, diagonal = hypot(CGFloat(w), CGFloat(h))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        if grey { c.setBlendMode(.saturation); c.setFillColor(CGColor(gray: 0.5, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.setBlendMode(.normal) }
        c.setFillColor(CGColor(gray: 0.12, alpha: 1)); for b in covers { c.fill(CGRect(x: b.minX * CGFloat(w), y: b.minY * CGFloat(h), width: b.width * CGFloat(w), height: b.height * CGFloat(h)).intersection(CGRect(x: 0, y: 0, width: w, height: h))) }
        var g = Seeded(seed), y = -diagonal / 2; let text = line + "     "
        c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2); c.rotate(by: .pi / 6)
        while y < diagonal / 2 {
            let f = size * CGFloat.random(in: 0.85...1.15, using: &g), alpha = min(0.9, CGFloat.random(in: 0.34...0.5, using: &g) * strength)
            func run(_ color: UIColor) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: f, weight: .semibold), .foregroundColor: color.withAlphaComponent(alpha)])) }
            // A dark and a light copy, so the words show on any background.
            let dark = run(UIColor(red: 0.1, green: 0.1, blue: 0.22, alpha: 1)), light = run(.white), wide = max(size, CTLineGetTypographicBounds(dark, nil, nil, nil))
            var x = -diagonal / 2 - CGFloat.random(in: 0...wide, using: &g)
            while x < diagonal / 2 { c.textPosition = CGPoint(x: x + f * 0.05, y: y - f * 0.05); CTLineDraw(light, c); c.textPosition = CGPoint(x: x, y: y); CTLineDraw(dark, c); x += wide }
            y += size * CGFloat.random(in: 2.3...3.1, using: &g) / max(0.5, density)
        }
        return c.makeImage()
    }
    private struct Seeded: RandomNumberGenerator { var s: UInt64; init(_ s: UInt64) { self.s = s }; mutating func next() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) } }
}

struct MarkView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @State private var mark = CopyMark()
    @State private var seed = UInt64.random(in: 0...UInt64.max)
    @State private var source: CGImage?
    @State private var shown: CGImage?
    @State private var busy = false
    @State private var made: VaultItem?
    @State private var failure: Failure?
    @State private var numbers = false
    @State private var faces = false
    @State private var finding = false
    private struct Look: Equatable { let mark: CopyMark, ready: Bool }
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Group { if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10)) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 220) } }.frame(maxWidth: .infinity, maxHeight: 340).accessibilityElement().accessibilityLabel("Preview: \(mark.line)") }
                Section {
                    TextField("Rental application, Oak Street", text: $mark.purpose).accessibilityLabel("Who or what it’s for").accessibilityIdentifier("mark-purpose").onChange(of: mark.purpose) { if mark.purpose.count > 60 { mark.purpose = String(mark.purpose.prefix(60)) } }
                    Toggle("Black and white", isOn: $mark.grey)
                    LabeledContent("Strength") { Slider(value: $mark.strength, in: 0.5...1.8).frame(maxWidth: 200).accessibilityIdentifier("mark-strength") }
                    LabeledContent("Lines") { Slider(value: $mark.density, in: 0.6...1.8).frame(maxWidth: 200).accessibilityIdentifier("mark-density") }
                    Toggle("Reference code", isOn: .init(get: { mark.reference != nil }, set: { mark.reference = $0 ? CopyMark.newReference() : nil })).accessibilityIdentifier("mark-reference")
                    if let r = mark.reference { Text("This copy says ref \(r). Keep a note of who you send it to.").font(.footnote).foregroundStyle(Color.inkSoft) }
                } header: { Text("Only for") } footer: { Text("The words become part of the picture. They make a copy hard to reuse, though someone skilled could still remove them.") }
                Section {
                    Toggle("Cover ID numbers, keep the last 4", isOn: $numbers).accessibilityIdentifier("mark-numbers")
                    Toggle("Cover the face photo", isOn: $faces).accessibilityIdentifier("mark-faces")
                } header: { Text("Cover") } footer: { Text("Found on your phone and covered solidly. Check the preview: something faint or unusual can be missed.") }
                Button(busy ? "Saving…" : finding ? "Finding what to cover…" : "Save the marked copy") { save() }.buttonStyle(PrimaryButton()).disabled(busy || finding || source == nil || mark.purpose.trimmingCharacters(in: .whitespaces).isEmpty).listRowInsets(.init()).listRowBackground(Color.clear)
            }.paperBackground().navigationTitle("Mark a copy").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            .navigationDestination(item: $made) { i in CollageDone(item: i) { dismiss() } }
        }.failureAlert($failure).interactiveDismissDisabled(busy)
        .task { do { let d = try await store.data(item); guard let i = await MediaTools.work({ MediaTools.downsample(d, max: 1800) }) else { throw VaultError.unsupported }; source = i } catch { failure = .init(error) } }
        .task(id: [numbers, faces, source != nil]) { guard let source else { return }; let n = numbers, f = faces; finding = n || f; let found = await MediaTools.work { CopyMark.sensitive(in: source, numbers: n, faces: f) }; if !Task.isCancelled { mark.covers = found; finding = false } }
        .task(id: Look(mark: mark, ready: source != nil)) { guard let source else { return }; let m = mark, s = seed; if let i = await MediaTools.work({ MediaTools.resize(source, max: 900).flatMap { m.draw(on: $0, seed: s) } }), !Task.isCancelled { shown = i } }
    }
    private func save() {
        guard let source else { return }; busy = true; let m = mark, s = seed
        Task {
            defer { busy = false }
            do {
                guard let d = await MediaTools.work({ m.draw(on: source, seed: s).flatMap { MediaTools.encode($0, type: .jpeg, quality: 0.85) } }) else { throw VaultError.unsupported }
                made = try await store.add(picture: d, name: "\((item.filename as NSString).deletingPathExtension) marked.jpg", type: .jpeg, from: item); Haptic.unfold()
            } catch { failure = .init(error) }
        }
    }
}
