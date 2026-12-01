import SwiftUI

/// Types on the TV by sending each character as a key press.
struct KeyboardSheet: View {
    let model: RemoteViewModel

    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("Type to send to your TV", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { model.press(.enter) }
                    .padding()
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .onChange(of: text) { old, new in sync(from: old, to: new) }

                HStack(spacing: 12) {
                    Button { Haptics.tap(); model.press(.delete) } label: {
                        Label("Delete", systemImage: "delete.left").frame(maxWidth: .infinity)
                    }
                    Button { Haptics.tap(); model.press(.enter) } label: {
                        Label("Enter", systemImage: "return").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                Spacer()
            }
            .padding()
            .navigationTitle("Keyboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }

    /// Mirrors appended and deleted characters to the TV; other edits (like autocorrect) are ignored.
    private func sync(from old: String, to new: String) {
        if new.count > old.count, new.hasPrefix(old) {
            new.dropFirst(old.count).forEach { model.type($0) }
        } else if new.count < old.count, old.hasPrefix(new) {
            for _ in 0..<(old.count - new.count) { model.press(.delete) }
        }
    }
}
