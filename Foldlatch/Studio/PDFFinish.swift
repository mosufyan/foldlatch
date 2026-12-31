import PDFKit
import SwiftUI

// MARK: Saving

/// What comes out of the PDF tool.
enum PDFOutput: String, CaseIterable, Identifiable { case one, pages, pictures, words; var id: Self { self }
    var title: String { switch self { case .one: "One PDF"; case .pages: "A PDF for each page"; case .pictures: "A picture of each page"; case .words: "Only the words" } }
    var note: String { switch self { case .one: "Everything in one file."; case .pages: "Splits the document, one page per file."; case .pictures: "JPEG pictures, for forms that won’t take a PDF."; case .words: "A text file. Scanned pages are read on your phone." } }
    var symbol: String { switch self { case .one: "doc.richtext"; case .pages: "square.split.1x2"; case .pictures: "photo.on.rectangle"; case .words: "text.alignleft" } }
    var isPDF: Bool { self == .one || self == .pages }
}

struct PDFSaveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let pages: Int, cropped: Int
    let save: (PDFOutput, PDFWork.Extras) -> Void
    @State private var output: PDFOutput
    @State private var extras: PDFWork.Extras
    /// `last` brings back what was chosen before, when someone returns to fix a word that wasn't found. The password itself is never kept,
    /// but the lock stays on and asks for it again, so nothing is saved unlocked by surprise.
    init(pages: Int, cropped: Int = 0, last: (output: PDFOutput, extras: PDFWork.Extras, locked: Bool)? = nil, save: @escaping (PDFOutput, PDFWork.Extras) -> Void) {
        self.pages = pages; self.cropped = cropped; self.save = save; var x = last?.extras ?? .init(); x.password = ""
        _output = State(initialValue: last?.output ?? .one); _locks = State(initialValue: last?.locked ?? false); _extras = State(initialValue: x)
    }
    @State private var locks: Bool
    @State private var again = ""
    @State private var suggested: String?
    private var problem: String? {
        guard locks, output.isPDF else { return nil }
        if !PDFWork.readable(extras.password) { return "Use only letters, numbers and symbols from an English keyboard. Some PDF readers, including Apple’s, can’t open a file whose password has accents or emoji." }
        if extras.password.count < 10 { return "Use at least 10 characters. A PDF password can be guessed by a computer at great speed, so longer is safer." }
        if PasswordStrength.of(extras.password) == .weak { return "This password is easy to guess. Try Suggest one." }
        return extras.password == again ? nil : "The two passwords don’t match yet."
    }
    private var redactNote: String {
        if output == .words { return "Words you black out are left out of the text. Check it before you send it." }
        var s = extras.hides.isEmpty && !extras.redactDetails ? "Blacked-out words are removed from the file, not just covered: pages with them are saved as pictures, so nothing can be copied out from under the box. Scans are read on your phone to find them." : "Pages with something to hide are saved as pictures, so the words are truly gone. Check every page before you send it."
        if output.isPDF, extras.clean { s += " Hidden data such as the author, comments, links and attachments is removed. Filled-in answers stay on the page, but can’t be edited." }
        return s
    }
    private var action: String {
        switch output { case .one: "Save PDF"; case .pages: pages == 1 ? "Save 1 PDF" : "Save \(pages) PDFs"; case .pictures: .inflect("Save ^[\(pages) picture](inflect: true)"); case .words: "Save the words" }
    }
    var body: some View {
        NavigationStack {
            PaperForm {
                Section {
                    ForEach(PDFOutput.allCases) { o in
                        Button { withAnimation(.snappy) { output = o }; Haptic.tap() } label: {
                            HStack(spacing: 14) {
                                Image(systemName: o.symbol).font(.title3).frame(width: 30).foregroundStyle(Color.studio)
                                VStack(alignment: .leading, spacing: 2) { Text(o.title).foregroundStyle(Color.ink); Text(o.note).font(.footnote).foregroundStyle(Color.inkSoft) }
                                Spacer(); Image(systemName: output == o ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(output == o ? Color.studio : Color.inkSoft.opacity(0.5))
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(output == o ? .isSelected : []).accessibilityIdentifier("pdf-out-\(o.rawValue)")
                    }
                } header: { Text("Save as") } footer: {
                    if cropped > 0, output.isPDF { Label(cropped == 1 ? "The page you cropped is saved as a picture, so what you cut off is gone from the file. Its text can’t be selected." : "The \(cropped) pages you cropped are saved as pictures, so what you cut off is gone from the file. Their text can’t be selected.", systemImage: "crop").accessibilityIdentifier("pdf-crop-note") }
                }
                if output != .words {
                    Section {
                        Toggle("Page numbers", isOn: $extras.numbers).accessibilityIdentifier("pdf-numbers")
                        TextField("Watermark, such as For the lease only", text: .init(get: { extras.watermark }, set: { extras.watermark = String($0.prefix(60)) })).accessibilityIdentifier("pdf-watermark")
                    } header: { Text("Add") } footer: { Text("A watermark runs across every page, so a copy can’t be used for anything else.") }
                }
                Section {
                    TextField("Words to black out, separated by commas", text: .init(get: { extras.redact }, set: { extras.redact = String($0.prefix(300)) })).submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("pdf-redact")
                    Toggle("Also black out emails, phone numbers and long numbers", isOn: $extras.redactDetails).accessibilityIdentifier("pdf-redact-details")
                    if output.isPDF { Toggle("Remove hidden data", isOn: $extras.clean).accessibilityIdentifier("pdf-clean") }
                } header: { Text("Privacy") } footer: { Text(redactNote) }
                if output.isPDF {
                    Section {
                        Toggle("Needs a password to open", isOn: $locks.animation()).accessibilityIdentifier("pdf-locks")
                        if locks { SecureField("Password", text: $extras.password).textContentType(.newPassword).accessibilityIdentifier("pdf-password"); SecureField("The same password again", text: $again).textContentType(.newPassword).accessibilityIdentifier("pdf-password-again")
                            if !extras.password.isEmpty { StrengthBar(password: extras.password) }
                            Button("Suggest one", systemImage: "wand.and.sparkles") { suggested = PasswordMaker.make(.init(memorable: true, words: 5)); extras.password = suggested ?? ""; again = extras.password }.accessibilityIdentifier("pdf-suggest")
                            if let suggested, suggested == extras.password { Text(suggested).font(.system(.body, design: .monospaced, weight: .medium)).textSelection(.enabled).accessibilityLabel("Suggested password, \(suggested)") } }
                    } header: { Text("Lock") } footer: { Text(locks ? (problem ?? "Ready. Locked with AES-256, the PDF 2.0 standard that Adobe, Preview, Chrome and Edge open. Send the password another way, such as a call, never in the same message as the file.") : "For sending. In your vault, your files are already locked.") }
                }
            }.safeAreaInset(edge: .bottom) {
                Button(action) { var x = extras.fitted(to: output); if !locks { x.password = "" }; save(output, x); dismiss() }
                    .buttonStyle(PrimaryButton()).disabled(problem != nil).padding(.horizontal).padding(.vertical, 10).background(.bar).accessibilityIdentifier("pdf-save-now")
            }.paperBackground().navigationTitle("Save").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }.presentationDetents([.large]).onDisappear { extras.password = ""; again = "" }
    }
}

// MARK: Marks shown on a page

/// Writing and signatures on top of a page picture, the way they will be saved.
struct MarkLayer: View {
    let marks: [PDFWork.Mark]
    var chosen: UUID? = nil
    var body: some View {
        GeometryReader { g in
            ForEach(marks) { m in
                let r = CGRect(x: m.frame.minX * g.size.width, y: m.frame.minY * g.size.height, width: m.frame.width * g.size.width, height: m.frame.height * g.size.height)
                Group {
                    if let ink = m.ink, let i = UIImage(data: ink) { Image(uiImage: i).resizable() }
                    else { Text(m.text ?? "").font(.system(size: max(1, r.height * 0.78))).foregroundStyle(Color(PDFWork.ink)).lineLimit(1).fixedSize().frame(width: r.width, height: r.height, alignment: .leading) }
                }.frame(width: r.width, height: r.height)
                .overlay { if chosen == m.id { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studio, style: .init(lineWidth: 1.5, dash: [5, 3])).padding(-5) } }
                .position(x: r.midX, y: r.midY)
            }
        }.allowsHitTesting(false)
    }
}

/// Darkens what a crop leaves out.
struct CropShade: View {
    let crop: CGRect?
    var body: some View {
        GeometryReader { g in
            if let c = crop {
                Path { p in p.addRect(CGRect(origin: .zero, size: g.size)); p.addRect(CGRect(x: c.minX * g.size.width, y: c.minY * g.size.height, width: c.width * g.size.width, height: c.height * g.size.height)) }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
            }
        }.allowsHitTesting(false)
    }
}

// MARK: Fill and sign

struct PDFSign: View {
    @Environment(\.dismiss) private var dismiss
    let image: () async -> CGImage?
    @State var marks: [PDFWork.Mark]
    let done: ([PDFWork.Mark]) -> Void
    @State private var shown: CGImage?
    @State private var chosen: UUID?
    @State private var signing = false
    @State private var typing = false
    @State private var words = ""
    @State private var moving: (id: UUID, from: CGRect)?
    private var aspect: CGFloat { shown.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0.71 }
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text(marks.isEmpty ? "Add your signature, words or the date, then drag each into place." : "Drag to move. Tap something to make it larger, smaller or remove it.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(.horizontal).contentTransition(.opacity)
                if let shown { page(shown) } else { Spacer(); ProgressView(); Spacer() }
                if let c = chosen, marks.contains(where: { $0.id == c }) { sizer(c).transition(.move(edge: .bottom).combined(with: .opacity)) }
                HStack(spacing: 10) {
                    add("Signature", "signature") { signing = true }
                    add("Words", "character.cursor.ibeam") { words = ""; typing = true }
                    add("Date", "calendar") { place(text: Date.now.formatted(date: .long, time: .omitted)) }
                }.padding(.horizontal)
            }.padding(.bottom, 8).frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).paperBackground().navigationTitle("Fill and sign").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Done") { done(marks); Haptic.crease(); dismiss() }.accessibilityIdentifier("sign-done") } }
            .sheet(isPresented: $signing) { SignaturePad { png, shape in place(ink: png, shape: shape) } }
            .alert("Words to add", isPresented: $typing) { TextField("Your name, an address or a note", text: $words).accessibilityIdentifier("sign-words"); Button("Add") { place(text: words.trimmingCharacters(in: .whitespacesAndNewlines)) }; Button("Cancel", role: .cancel) {} }
        }.task { shown = await image() }
    }
    private func page(_ i: CGImage) -> some View {
        Image(decorative: i, scale: 1).resizable().scaledToFit().overlay { MarkLayer(marks: marks, chosen: chosen) }.overlay { GeometryReader { g in
            ForEach(marks) { m in
                Color.white.opacity(0.001).frame(width: max(44, m.frame.width * g.size.width), height: max(44, m.frame.height * g.size.height)).position(x: m.frame.midX * g.size.width, y: m.frame.midY * g.size.height)
                    .onTapGesture { withAnimation(.snappy) { chosen = chosen == m.id ? nil : m.id }; Haptic.tap() }
                    .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                        if moving?.id != m.id { moving = (m.id, m.frame); chosen = m.id }
                        guard let from = moving?.from, let k = marks.firstIndex(where: { $0.id == m.id }) else { return }
                        marks[k].frame.origin = CGPoint(x: min(max(0, from.minX + v.translation.width / g.size.width), 1 - from.width), y: min(max(0, from.minY + v.translation.height / g.size.height), 1 - from.height))
                    }.onEnded { _ in moving = nil; Haptic.tap() })
                    .accessibilityElement().accessibilityLabel(m.ink != nil ? "Signature" : (m.text ?? "")).accessibilityIdentifier("mark-\(m.ink != nil ? "signature" : "words")")
            }
        } }.shadow(color: .black.opacity(0.18), radius: 8, y: 4).padding(.horizontal).frame(maxHeight: .infinity).accessibilityElement(children: .contain).accessibilityIdentifier("sign-page")
    }
    private func sizer(_ id: UUID) -> some View {
        HStack(spacing: 6) {
            Button("Smaller", systemImage: "minus.magnifyingglass") { scale(id, 0.85) }
            Button("Larger", systemImage: "plus.magnifyingglass") { scale(id, 1.18) }
            Divider().frame(height: 22)
            Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(.snappy) { marks.removeAll { $0.id == id }; chosen = nil }; Haptic.crease() }
        }.labelStyle(.iconOnly).font(.title3).frame(minHeight: 44).padding(.horizontal, 16).glassEffect(in: .capsule)
    }
    private func add(_ t: String, _ s: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { VStack(spacing: 6) { Image(systemName: s).font(.title2); Text(t).font(.footnote.weight(.semibold)) }.frame(maxWidth: .infinity, minHeight: 64) }
            .buttonStyle(.plain).foregroundStyle(Color.ink).background(Color.sheet, in: .rect(cornerRadius: 16)).accessibilityIdentifier("sign-add-\(t.lowercased())")
    }
    private func scale(_ id: UUID, _ k: CGFloat) {
        guard let n = marks.firstIndex(where: { $0.id == id }) else { return }; let f = marks[n].frame, w = min(0.95, max(0.04, f.width * k)), h = f.height * w / f.width
        guard h <= 0.6 else { Haptic.refuse(); return }
        withAnimation(.snappy) { marks[n].frame = CGRect(x: min(max(0, f.midX - w / 2), 1 - w), y: min(max(0, f.midY - h / 2), 1 - h), width: w, height: h) }; Haptic.tap()
    }
    /// New things arrive in the middle of the page, already chosen, so they can be moved straight away.
    private func place(text: String? = nil, ink: Data? = nil, shape: CGFloat = 3) {
        var w: CGFloat, h: CGFloat
        if let text { guard !text.isEmpty else { return }; h = 0.028; let size = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 0.78 * h * 1000)]); w = min(0.9, size.width / (1000 * aspect) + 0.01) }
        else { w = 0.36; h = w * aspect / shape }
        let m = PDFWork.Mark(frame: CGRect(x: 0.5 - w / 2, y: 0.5 - h / 2, width: w, height: h), text: text, ink: ink)
        withAnimation(.snappy) { marks.append(m); chosen = m.id }; Haptic.unfold()
    }
}

/// Signing with a finger. The signature is kept only in this document; it isn't saved anywhere else.
struct SignaturePad: View {
    @Environment(\.dismiss) private var dismiss
    let done: (Data, CGFloat) -> Void
    @State private var lines: [[CGPoint]] = []
    @State private var now: [CGPoint] = []
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 20).fill(.white).shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    Rectangle().fill(Color.inkSoft.opacity(0.35)).frame(height: 1).padding(.horizontal, 28).padding(.bottom, 54)
                    Text("Sign above the line").font(.footnote).foregroundStyle(Color.inkSoft).padding(.leading, 28).padding(.bottom, 26).opacity(lines.isEmpty && now.isEmpty ? 1 : 0)
                    Canvas { c, _ in for l in lines + [now] { c.stroke(path(l), with: .color(Color(PDFWork.ink)), style: .init(lineWidth: 3.2, lineCap: .round, lineJoin: .round)) } }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { now.append($0.location) }.onEnded { _ in if now.count > 1 { lines.append(now) }; now = [] })
                        .accessibilityLabel("Signature area").accessibilityIdentifier("signature-pad")
                }.frame(height: 260).padding(.horizontal)
                Text("Your signature stays in this document only.").font(.footnote).foregroundStyle(Color.inkSoft)
                Spacer()
            }.padding(.top, 24).foregroundStyle(Color.ink).paperBackground().navigationTitle("Signature").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Clear", systemImage: "arrow.counterclockwise") { withAnimation { lines = [] } }.disabled(lines.isEmpty) }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { if let (d, s) = render() { done(d, s); dismiss() } }.disabled(lines.isEmpty).accessibilityIdentifier("signature-add") }
            }
        }.presentationDetents([.medium, .large])
    }
    private func path(_ l: [CGPoint]) -> Path { var p = Path(); guard let f = l.first else { return p }; p.move(to: f); for (a, b) in zip(l, l.dropFirst()) { p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }; if let z = l.last { p.addLine(to: z) }; return p }
    /// Only the strokes, on a clear background, cut close.
    private func render() -> (Data, CGFloat)? {
        let all = lines.flatMap { $0 }; guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max() else { return nil }
        let box = CGRect(x: x0, y: y0, width: max(x1 - x0, 20), height: max(y1 - y0, 20)).insetBy(dx: -4, dy: -4), f = UIGraphicsImageRendererFormat(); f.scale = 4; f.opaque = false
        let i = UIGraphicsImageRenderer(size: box.size, format: f).image { c in
            c.cgContext.translateBy(x: -box.minX, y: -box.minY); PDFWork.ink.setStroke()
            for l in lines { let b = UIBezierPath(cgPath: path(l).cgPath); b.lineWidth = 3.2; b.lineCapStyle = .round; b.lineJoinStyle = .round; b.stroke() }
        }
        return i.pngData().map { ($0, box.width / box.height) }
    }
}

// MARK: Crop

struct PDFCrop: View {
    @Environment(\.dismiss) private var dismiss
    let image: () async -> CGImage?
    @State var crop: CGRect
    let done: (CGRect?) -> Void
    @State private var shown: CGImage?
    @State private var from: CGRect?
    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text("Drag the corners to keep only part of the page. It’s saved as a picture, so what you leave out is gone from the file and text can’t be selected.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(.horizontal)
                if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().overlay { CropShade(crop: crop) }.overlay { GeometryReader { g in frame(g.size) } }.shadow(color: .black.opacity(0.18), radius: 8, y: 4).padding(24).frame(maxHeight: .infinity).accessibilityElement(children: .contain).accessibilityIdentifier("crop-page") }
                else { Spacer(); ProgressView(); Spacer() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).paperBackground().navigationTitle("Crop").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Whole page", systemImage: "arrow.up.left.and.arrow.down.right") { withAnimation(.snappy) { crop = Self.whole } }.disabled(crop == Self.whole) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done(crop.width > 0.995 && crop.height > 0.995 ? nil : crop); Haptic.crease(); dismiss() }.accessibilityIdentifier("crop-done") }
            }
        }.task { shown = await image() }
    }
    private func frame(_ s: CGSize) -> some View {
        let r = CGRect(x: crop.minX * s.width, y: crop.minY * s.height, width: crop.width * s.width, height: crop.height * s.height)
        return ZStack {
            Rectangle().strokeBorder(.white, lineWidth: 2).shadow(color: .black.opacity(0.4), radius: 2).frame(width: r.width, height: r.height).contentShape(.rect).position(x: r.midX, y: r.midY)
                .gesture(DragGesture().onChanged { v in let f = from ?? crop; from = f; crop.origin = CGPoint(x: min(max(0, f.minX + v.translation.width / s.width), 1 - f.width), y: min(max(0, f.minY + v.translation.height / s.height), 1 - f.height)) }.onEnded { _ in from = nil })
            ForEach(0..<4, id: \.self) { k in
                let left = k % 2 == 0, top = k < 2
                Circle().fill(.white).frame(width: 22, height: 22).shadow(color: .black.opacity(0.35), radius: 3).frame(width: 44, height: 44).contentShape(.rect)
                    .position(x: left ? r.minX : r.maxX, y: top ? r.minY : r.maxY)
                    .gesture(DragGesture().onChanged { v in move(k, by: v.translation, in: s) }.onEnded { _ in from = nil; Haptic.tap() })
                    .accessibilityLabel("\(top ? "Top" : "Bottom") \(left ? "left" : "right") corner").accessibilityIdentifier("crop-corner-\(k)")
            }
        }
    }
    private func move(_ k: Int, by t: CGSize, in s: CGSize) {
        let f = from ?? crop; from = f; let dx = t.width / s.width, dy = t.height / s.height, least = 0.08
        var x0 = f.minX, y0 = f.minY, x1 = f.maxX, y1 = f.maxY
        if k % 2 == 0 { x0 = min(max(0, x0 + dx), x1 - least) } else { x1 = max(min(1, x1 + dx), x0 + least) }
        if k < 2 { y0 = min(max(0, y0 + dy), y1 - least) } else { y1 = max(min(1, y1 + dy), y0 + least) }
        crop = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

// MARK: Opening a locked PDF in the vault

struct LockedPDF: View {
    let doc: PDFDocument
    let opened: () -> Void
    @State private var password = ""
    @State private var wrong = 0
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.doc").font(.system(size: 52)).foregroundStyle(.white.opacity(0.85)).symbolEffect(.wiggle, value: wrong)
            Text("This PDF needs its password").font(.title3.weight(.semibold))
            Text("The password is only for this file. Foldlatch doesn’t keep it.").font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            SecureField("Password", text: $password).padding(14).background(.white.opacity(0.12), in: .rect(cornerRadius: 12)).frame(maxWidth: 320).submitLabel(.go).onSubmit(open).accessibilityIdentifier("locked-pdf-password")
            Button("Open", action: open).buttonStyle(PrimaryButton()).frame(maxWidth: 320).disabled(password.isEmpty)
        }.padding(30).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }
    private func open() { let p = password; password = ""; if doc.unlock(withPassword: p) { Haptic.unfold(); opened() } else { wrong += 1; Haptic.refuse() } }
}
