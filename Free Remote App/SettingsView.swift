import SwiftUI

struct SettingsView: View {
    let model: RemoteViewModel
    @State private var confirmingReset = false
    @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    @AppStorage(Haptics.strengthKey) private var hapticStrength: HapticStrength = .medium
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Paired TVs") {
                    if model.pairedDevices.isEmpty {
                        Text("No TVs paired yet. Pick one from the menu at the top of the remote.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.pairedDevices) { device in
                        VStack(alignment: .leading) {
                            Text(device.name)
                            Text(device.host).font(.footnote).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { model.forget(device) }
                        }
                    }
                }

                Section("Remote") {
                    NavigationLink {
                        AppsSettingsView(library: model.apps)
                    } label: {
                        Label("Apps", systemImage: "square.grid.2x2")
                    }
                }

                Section("Feedback") {
                    Toggle("Haptic feedback", isOn: $hapticsEnabled)
                    if hapticsEnabled {
                        Picker("Strength", selection: $hapticStrength) {
                            ForEach(HapticStrength.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .onChange(of: hapticStrength) { _, strength in Haptics.play(strength) }
                    }
                }

                Section("Privacy") {
                    Label("No ads, ever.", systemImage: "nosign")
                    Label("No tracking or analytics.", systemImage: "eye.slash")
                    Label("Everything stays between your phone and your TV on your Wi-Fi.", systemImage: "wifi")
                }

                Section {
                    Button("Reset all pairings", role: .destructive) { confirmingReset = true }
                } header: {
                    Text("Troubleshooting")
                } footer: {
                    Text("If a TV stops responding, forget it here and pair it again.")
                }

                Section {
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Reset all pairings?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) {
                    model.pairedDevices.forEach { model.forget($0) }
                    ClientIdentity.reset()
                }
            } message: {
                Text("You'll need to pair each TV again.")
            }
        }
    }
}
