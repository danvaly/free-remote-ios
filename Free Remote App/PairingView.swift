import SwiftUI

struct PairingView: View {
    let model: RemoteViewModel
    let device: TVDevice

    @State private var flow: PairingFlow
    @State private var code = ""
    @FocusState private var codeFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: RemoteViewModel, device: TVDevice) {
        self.model = model
        self.device = device
        _flow = State(initialValue: PairingFlow(device: device))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "tv").font(.system(size: 56)).foregroundStyle(.secondary)
                Text("Pair with \(device.name)").font(.title2.weight(.semibold))
                content
                Spacer()
            }
            .padding(24)
            .padding(.top, 24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { flow.cancel(); dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(flow.phase == .verifying)
        .task { await flow.start() }
        .onDisappear { flow.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        switch flow.phase {
        case .connecting:
            VStack(spacing: 12) {
                ProgressView()
                Text("Connecting to your TV…").foregroundStyle(.secondary)
            }
        case .enterCode, .verifying:
            VStack(spacing: 16) {
                Text("Enter the 6-character code now showing on your TV.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                TextField("ABC123", text: $code)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($codeFocused)
                    .padding()
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                    .disabled(flow.phase == .verifying)
                    .onChange(of: code) { _, value in
                        let filtered = String(value.uppercased().filter(\.isHexDigit).prefix(6))
                        if filtered != value { code = filtered }
                        if filtered.count == 6 { Task { await submit(filtered) } }
                    }
                    .onAppear { codeFocused = true }
                if flow.phase == .verifying { ProgressView() }
            }
        case .failed(let message):
            VStack(spacing: 16) {
                Text(message).multilineTextAlignment(.center)
                Button("Try again") {
                    code = ""
                    Task { await flow.start() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func submit(_ value: String) async {
        if await flow.submit(code: value) {
            model.pairingCompleted(device)
        }
    }
}
