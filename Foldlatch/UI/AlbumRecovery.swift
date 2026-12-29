import SwiftUI

/// Asks for the recovery key, whole or as two sheets, and hands it to whoever needs it. An album's PIN can only be undone with it.
struct RecoveryKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let explanation: String
    let button: String
    let action: @MainActor (RecoveryKey) async throws -> Void
    @State private var key = ""
    @State private var second = ""
    @State private var sheets = false
    @State private var busy = false
    @State private var failure: Failure?

    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Text(explanation).padding(.vertical, 4) }
                Section { Picker("I have", selection: $sheets) { Text("Recovery key").tag(false); Text("Two sheets").tag(true) }.pickerStyle(.segmented) }
                Section { field($key, "album-key") } header: { Text(sheets ? "First sheet" : "Recovery key") } footer: { if !sheets { Text(Self.footer) } }
                if sheets { Section { field($second, "album-key-2") } header: { Text("Second sheet") } footer: { Text(Self.footer) } }
                Section { Button(button) { go() }.disabled(key.isEmpty || (sheets && second.isEmpty)).accessibilityIdentifier("album-key-go") }
            }
            .paperBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            .disabled(busy).overlay { if busy { ProgressView("Checking…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16)) } }
            .failureAlert($failure)
        }.interactiveDismissDisabled(busy)
    }

    private static let footer = "It’s checked against this vault, and never kept."
    private func field(_ b: Binding<String>, _ id: String) -> some View {
        TextField("XXXX-XXXX-…", text: b, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled().accessibilityIdentifier(id)
    }
    private func typed() throws -> RecoveryKey { try sheets ? RecoverySheets.combine(key, second) : RecoveryKey(text: key) }
    private func go() {
        busy = true
        Task { defer { busy = false }; do { let r = try typed(); try await action(r); key = ""; second = ""; dismiss() } catch { failure = .init(error); Haptic.refuse() } }
    }
}
