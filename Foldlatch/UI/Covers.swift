import SwiftUI

/// What the locked app looks like. Each cover is an app that really works, so a quick look shows nothing odd.
enum LockCover: String, CaseIterable, Identifiable {
    case none, calculator, notes, stopwatch
    var id: Self { self }
    var title: String { switch self { case .none: "No cover"; case .calculator: "Calculator"; case .notes: "Notes"; case .stopwatch: "Stopwatch" } }
    /// The Home Screen icon that goes with it.
    var icon: String? { switch self { case .none: nil; case .calculator: "IconSums"; case .notes: "IconNotes"; case .stopwatch: "IconTimer" } }
    var preview: String { switch self { case .none: "AppIconPreview"; case .calculator: "IconSumsPreview"; case .notes: "IconNotesPreview"; case .stopwatch: "IconTimerPreview" } }
    var opens: String {
        switch self {
        case .none: "The PIN pad, as usual."
        case .calculator: "Type your PIN and press =. Or hold the display."
        case .notes: "Type your PIN in the search box and press Search. Or hold the word Notes."
        case .stopwatch: "Hold the time for a second."
        }
    }
}

/// Only digits, and only as many as a PIN has, count as a try. Ordinary use never uses up PIN attempts.
func coverPIN(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespaces); return (6...12).contains(t.count) && t.allSatisfy(\.isNumber) ? t : nil }

// MARK: Calculator

/// A calculator that works. Typing a PIN and pressing = opens the vault it belongs to; holding the display shows the PIN pad.
struct CalculatorCover: View {
    @Environment(AppModel.self) private var model
    let reveal: () -> Void
    @State private var sum = Calculator()
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private let rows = [["C", "±", "%", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["0", ".", "="]]
    private static let accent = Color(red: 0.15, green: 0.69, blue: 0.63)
    var body: some View {
        GeometryReader { g in
            let gap: CGFloat = 14, side = min((min(g.size.width, 460) - 32 - gap * 3) / 4, 92)
            VStack(spacing: gap) {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(sum.pending ?? " ").font(.system(size: 26, weight: .regular, design: .rounded)).foregroundStyle(dark ? .white.opacity(0.45) : .black.opacity(0.4)).lineLimit(1).contentTransition(.numericText())
                    Text(sum.display).font(.system(size: 84, weight: .light, design: .rounded)).foregroundStyle(dark ? Color.white : Color(red: 0.1, green: 0.11, blue: 0.15)).minimumScaleFactor(0.3).lineLimit(1).contentTransition(.numericText()).animation(.snappy(duration: 0.18), value: sum.display)
                }.frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 8).padding(.bottom, 10)
                .contentShape(.rect).onLongPressGesture(minimumDuration: 1.2, perform: reveal).accessibilityElement(children: .combine).accessibilityAction(named: "Show PIN pad", reveal).accessibilityIdentifier("calculator-display")
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: gap) { ForEach(row, id: \.self) { k in key(k, width: k == "0" ? side * 2 + gap : side, height: side) } }
                }
            }.padding(16).padding(.bottom, 8).frame(maxWidth: 460).frame(maxWidth: .infinity)
        }
        .background(LinearGradient(colors: dark ? [Color(red: 0.16, green: 0.18, blue: 0.24), Color(red: 0.06, green: 0.07, blue: 0.10)] : [Color(red: 0.96, green: 0.97, blue: 0.98), Color(red: 0.88, green: 0.90, blue: 0.93)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
    private func key(_ k: String, width: CGFloat, height: CGFloat) -> some View {
        let op = "÷×−+".contains(k), eq = k == "=", top = "C±%".contains(k), on = op && sum.operation == k
        let fill: AnyShapeStyle = eq ? AnyShapeStyle(Self.accent.gradient) : on ? AnyShapeStyle(dark ? Color.white : Self.accent.opacity(0.18)) : op ? AnyShapeStyle((dark ? Color(red: 0.26, green: 0.29, blue: 0.36) : Color(red: 0.86, green: 0.95, blue: 0.93)).gradient) : top ? AnyShapeStyle((dark ? Color(red: 0.62, green: 0.65, blue: 0.71) : Color(red: 0.80, green: 0.83, blue: 0.88)).gradient) : AnyShapeStyle((dark ? Color(red: 0.20, green: 0.22, blue: 0.28) : Color.white).gradient)
        return Button { press(k) } label: {
            Text(k == "C" && erases ? "⌫" : k).font(.system(size: op || eq ? 38 : 32, weight: op || eq ? .medium : .regular, design: .rounded))
                .foregroundStyle(on ? Self.accent : top ? Color(red: 0.08, green: 0.09, blue: 0.12) : op ? (dark ? Self.accent : Color(red: 0.05, green: 0.48, blue: 0.43)) : dark ? .white : Color(red: 0.1, green: 0.11, blue: 0.15))
                .frame(width: width, height: height).background(fill, in: .capsule)
                .overlay { Capsule().strokeBorder((dark ? Color.white : .black).opacity(top ? 0 : 0.06), lineWidth: 1) }
                .shadow(color: .black.opacity(dark ? 0.35 : 0.1), radius: 6, y: 4)
        }.buttonStyle(KeyPress()).accessibilityLabel(k == "C" && erases ? "Delete" : k)
    }
    /// While typing a number, the clear key removes one digit. After a result it clears.
    private var erases: Bool { !sum.fresh && sum.display != "0" }
    private func press(_ k: String) {
        Haptic.tap()
        if k == "C", erases { withAnimation(.snappy(duration: 0.15)) { sum.erase() }; return }
        if k == "=", let pin = sum.possiblePIN { Task { try? await model.unlock(pin: pin, pad: false) } }
        withAnimation(.snappy(duration: 0.15)) { sum.press(k) }
    }
}

private struct KeyPress: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.brightness(c.isPressed ? 0.12 : 0).scaleEffect(c.isPressed ? 0.94 : 1).animation(.snappy(duration: 0.12), value: c.isPressed) }
}

struct Calculator: Equatable {
    private(set) var entry = "0"
    private var stored: Decimal?
    private(set) var op: String?
    private(set) var fresh = true
    var display: String { entry }
    var operation: String? { fresh ? op : nil }
    /// The sum in progress, such as "12 +".
    var pending: String? { stored.flatMap { s in op.map { "\(text(s)) \($0)" } } }
    /// Only digits typed with no sum in progress count, so ordinary arithmetic never uses up PIN attempts.
    var possiblePIN: String? { op == nil && !fresh ? coverPIN(entry) : nil }

    mutating func press(_ k: String) {
        switch k {
        case "C": self = Calculator()
        case "±": if entry != "0", let v = value { entry = text(-v) }
        case "%": if let v = value { entry = text(v / 100); fresh = true }
        case ".": if fresh { entry = "0."; fresh = false } else if !entry.contains(".") { entry += "." }
        case "+", "−", "×", "÷": if !fresh || op == nil { equals() }; stored = value; op = stored == nil ? nil : k; fresh = true
        case "=": equals(); op = nil; stored = nil; fresh = true
        default: if fresh { entry = k; fresh = false } else if entry.count < 12 { entry += k }
        }
    }
    mutating func erase() { guard !fresh else { return }; entry.removeLast(); if entry.isEmpty || entry == "-" { entry = "0"; fresh = true } }
    private var value: Decimal? { Decimal(string: entry, locale: Locale(identifier: "en_US_POSIX")) }
    private mutating func equals() {
        guard let a = stored, let b = value, let op else { return }
        if op == "÷", b == 0 { entry = "Error"; return }
        entry = text(op == "+" ? a + b : op == "−" ? a - b : op == "×" ? a * b : a / b)
    }
    private func text(_ d: Decimal) -> String { var x = d, r = Decimal(); NSDecimalRound(&r, &x, 8, .plain); return "\(r)" }
}

// MARK: Notes

/// A plain notes app. These notes are a cover: they live outside the vault, as any notes app's would.
struct NotesCover: View {
    @Environment(AppModel.self) private var model
    let reveal: () -> Void
    @AppStorage("coverNotes") private var saved = ""
    @State private var search = ""
    @State private var editing: Int?
    @FocusState private var writing: Bool
    private var notes: [String] { (try? JSONDecoder().decode([String].self, from: Data(saved.utf8))) ?? [] }
    private static let paper = Color(light: 0xFFFBF4, dark: 0x16171C), card = Color(light: 0xFFFFFF, dark: 0x23252C), ink = Color(light: 0x292B3D, dark: 0xF2EFE8), accent = Color(red: 0.91, green: 0.35, blue: 0.29)
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Notes").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Self.ink).padding(.top, 12)
                .contentShape(.rect).onLongPressGesture(minimumDuration: 1.2, perform: reveal).accessibilityAction(named: "Show PIN pad", reveal).accessibilityIdentifier("notes-title")
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Search", text: $search).submitLabel(.search).onSubmit(find).keyboardType(.default).autocorrectionDisabled().accessibilityIdentifier("notes-search") }
                .padding(12).background(Self.ink.opacity(0.06), in: .rect(cornerRadius: 14))
            ScrollView {
                LazyVStack(spacing: 10) {
                    let shown = notes.enumerated().filter { search.isEmpty || $0.element.localizedCaseInsensitiveContains(search) }
                    if shown.isEmpty { Text(notes.isEmpty ? "No notes yet. Tap the pencil to write one." : "No notes match.").font(.subheadline).foregroundStyle(.secondary).padding(.top, 40) }
                    ForEach(shown, id: \.offset) { n, t in
                        Button { editing = n } label: {
                            VStack(alignment: .leading, spacing: 4) { Text(firstLine(t)).font(.headline).foregroundStyle(Self.ink).lineLimit(1); Text(rest(t)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(Self.card, in: .rect(cornerRadius: 16)).shadow(color: .black.opacity(0.06), radius: 6, y: 3)
                        }.buttonStyle(.plain)
                    }
                }.padding(.bottom, 90)
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.horizontal, 20).frame(maxWidth: 640).frame(maxWidth: .infinity).background(Self.paper.ignoresSafeArea())
        .overlay(alignment: .bottomTrailing) {
            Button { var all = notes; all.insert("", at: 0); store(all); editing = 0 } label: { Image(systemName: "square.and.pencil").font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 62, height: 62).background(Self.accent.gradient, in: .circle).shadow(color: Self.accent.opacity(0.4), radius: 10, y: 5) }
                .padding(24).accessibilityLabel("New note")
        }
        .sheet(item: .init(get: { editing.map { Editing(id: $0) } }, set: { editing = $0?.id }), onDismiss: { store(notes.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }) { e in
            NavigationStack {
                ScrollView { TextField("Write something", text: .init(get: { notes.indices.contains(e.id) ? notes[e.id] : "" }, set: { var all = notes; if all.indices.contains(e.id) { all[e.id] = $0; store(all) } }), axis: .vertical)
                    .font(.body).foregroundStyle(Self.ink).focused($writing).accessibilityIdentifier("note-text").padding(20).frame(maxWidth: .infinity, alignment: .leading) }.background(Self.paper).onAppear { writing = true }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editing = nil; store(notes.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) } }; ToolbarItem(placement: .destructiveAction) { Button("Delete", systemImage: "trash", role: .destructive) { var all = notes; if all.indices.contains(e.id) { all.remove(at: e.id) }; editing = nil; store(all) } } }
            }
        }
    }
    private struct Editing: Identifiable { let id: Int }
    private func store(_ all: [String]) { saved = (try? String(decoding: JSONEncoder().encode(all), as: UTF8.self)) ?? "[]" }
    private func firstLine(_ t: String) -> String { let f = t.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""; return f.isEmpty ? "New note" : f }
    private func rest(_ t: String) -> String { t.split(separator: "\n", omittingEmptySubsequences: true).dropFirst().joined(separator: " ") }
    private func find() { if let pin = coverPIN(search) { search = ""; Task { try? await model.unlock(pin: pin, pad: false) } } }
}

// MARK: Stopwatch

/// A stopwatch with laps. Holding the time shows the PIN pad.
struct StopwatchCover: View {
    let reveal: () -> Void
    @State private var started: Date?
    @State private var before: TimeInterval = 0
    @State private var laps: [TimeInterval] = []
    private static let go = Color(red: 0.22, green: 0.78, blue: 0.47), stop = Color(red: 0.94, green: 0.33, blue: 0.29), back = Color(light: 0xF6F7F9, dark: 0x0D0F14), ink = Color(light: 0x16181F, dark: 0xFFFFFF)
    var body: some View {
        VStack(spacing: 28) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: started == nil)) { t in
                let now = elapsed(t.date)
                ZStack {
                    Circle().stroke(Self.ink.opacity(0.08), lineWidth: 10)
                    Circle().trim(from: 0, to: (now.truncatingRemainder(dividingBy: 60)) / 60).stroke(Self.go.gradient, style: .init(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(format(now)).font(.system(size: 58, weight: .light, design: .rounded)).monospacedDigit().foregroundStyle(Self.ink).minimumScaleFactor(0.5).padding(30)
                }.frame(maxWidth: 320, maxHeight: 320).padding(.top, 20)
            }
            .contentShape(.rect).onLongPressGesture(minimumDuration: 1.2, perform: reveal).accessibilityAction(named: "Show PIN pad", reveal).accessibilityIdentifier("stopwatch-time")
            HStack {
                round(started == nil ? (before > 0 ? "Reset" : "Lap") : "Lap", Self.ink.opacity(0.1), Self.ink) { if started != nil { laps.insert(elapsed(.now) - laps.reduce(0, +), at: 0) } else { before = 0; laps = [] } }.disabled(started == nil && before == 0)
                Spacer()
                round(started == nil ? "Start" : "Stop", (started == nil ? Self.go : Self.stop).opacity(0.25), started == nil ? Self.go : Self.stop) { if let s = started { before += Date.now.timeIntervalSince(s); started = nil } else { started = .now } }
            }.padding(.horizontal, 28)
            List { ForEach(Array(laps.enumerated()), id: \.offset) { n, l in HStack { Text("Lap \(laps.count - n)"); Spacer(); Text(format(l)).monospacedDigit() }.foregroundStyle(Self.ink).listRowBackground(Color.clear) } }.listStyle(.plain).scrollContentBackground(.hidden)
        }.padding(.horizontal).frame(maxWidth: 520).frame(maxWidth: .infinity).background(Self.back.ignoresSafeArea())
    }
    private func elapsed(_ d: Date) -> TimeInterval { before + (started.map { d.timeIntervalSince($0) } ?? 0) }
    private func format(_ t: TimeInterval) -> String { let c = Int(t * 100); return String(format: "%02d:%02d.%02d", c / 6000, (c / 100) % 60, c % 100) }
    private func round(_ t: String, _ back: Color, _ fore: Color, _ act: @escaping () -> Void) -> some View {
        Button { Haptic.tap(); withAnimation(.snappy) { act() } } label: { Text(t).font(.headline).foregroundStyle(fore).frame(width: 88, height: 88).background(back, in: .circle).overlay { Circle().strokeBorder(back, lineWidth: 2).padding(-5) } }.buttonStyle(KeyPress())
    }
}
