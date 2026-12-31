import PDFKit
import SwiftUI
import Vision

/// The words in one picture or page, read on this phone when asked for and kept nowhere.
struct WordsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    /// The PDF and page on screen, if that's what is open.
    var page: PageShown?
    @State private var words: String?
    @State private var copied = false
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            Group {
                if let failure { ContentUnavailableView("Can’t read this", systemImage: "exclamationmark.triangle", description: Text(failure)) }
                else if let words, words.isEmpty { ContentUnavailableView("No words found", systemImage: "text.viewfinder", description: Text("Foldlatch couldn’t see any writing here.")) }
                else if let words {
                    WordsText(text: words)
                        .safeAreaInset(edge: .bottom) {
                            VStack(spacing: 8) {
                                Button { UIPasteboard.general.setSecret(words); copied = true; Haptic.tap(); AccessibilityNotification.Announcement("Copied for 1 minute").post() } label: { Label(copied ? "Copied for 1 minute" : "Copy all", systemImage: copied ? "checkmark" : "doc.on.doc") }.buttonStyle(PrimaryButton()).accessibilityIdentifier("words-copy")
                                Text("Read on this phone. Copied words stay on this phone and clear after a minute.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }.dynamicTypeSize(...DynamicTypeSize.accessibility3).padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: 560).frame(maxWidth: .infinity).background(Color.paper)
                        }
                } else { ProgressView("Reading…") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea())
            .navigationTitle(page.map { $0.doc.pageCount > 1 ? "Words on page \($0.number + 1)" : "Words" } ?? "Words").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            do {
                if let page { words = await Words.read(page) } else { let d = try await store.data(item); words = await MediaTools.work { MediaTools.downsample(d, max: 4096).map(Words.read) ?? "" } }
            } catch { failure = error.localizedDescription }
        }
    }
}

struct PageShown { let item: UUID, doc: PDFDocument, number: Int }

enum Words {
    static func read(_ i: CGImage) -> String {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: i).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    /// A page's own text, or what can be read in it if it's only a picture, such as a scan.
    @MainActor static func read(_ p: PageShown) async -> String {
        guard let page = p.doc.page(at: p.number) else { return "" }
        let own = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines); if own.count >= 20 { return own }
        guard let i = PDFWork.image(page, side: 2400) else { return own }
        let seen = await MediaTools.work { read(i) }; return seen.isEmpty ? own : seen
    }
}

/// Words that can be selected. Copying a part is protected like copying it all, and nothing else can be done with it:
/// the usual menu would also look words up, translate or share them.
struct WordsText: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> Field {
        let v = Field(); v.isEditable = false; v.isSelectable = true; v.dataDetectorTypes = []; v.textDragInteraction?.isEnabled = false; v.writingToolsBehavior = .none
        v.font = .preferredFont(forTextStyle: .body); v.adjustsFontForContentSizeCategory = true; v.textColor = UIColor(Color.ink); v.backgroundColor = .clear
        v.textContainerInset = .init(top: 16, left: 16, bottom: 16, right: 16); v.accessibilityLabel = "Words"; v.accessibilityIdentifier = "words-text"; v.text = text
        return v
    }
    func updateUIView(_ v: Field, context: Context) { if v.text != text { v.text = text }; v.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light }
    final class Field: UITextView {
        var board = UIPasteboard.general
        override func copy(_ sender: Any?) { if let r = selectedTextRange, let s = self.text(in: r), !s.isEmpty { board.setSecret(s) } }
        override func canPerformAction(_ a: Selector, withSender s: Any?) -> Bool { [#selector(copy(_:)), #selector(select(_:)), #selector(selectAll(_:))].contains(a) && super.canPerformAction(a, withSender: s) }
        override func buildMenu(with b: any UIMenuBuilder) { super.buildMenu(with: b); for m in [UIMenu.Identifier.lookup, .learn, .replace, .share, .textStyle, .find] { b.remove(menu: m) } }
    }
}
