import SwiftUI

/// Pager page with the user's saved channels for the selected TV. Tap one to switch to it.
struct ChannelsPage: View {
    let model: RemoteViewModel

    @State private var editing: TVChannel?
    @State private var managing = false
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 12)]

    var body: some View {
        Group {
            if model.selectedDevice == nil {
                Text("Choose your TV first to save its channels.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .sheet(item: $editing) { ChannelEditor(model: model, channel: $0) }
        .sheet(isPresented: $managing) { ChannelManager(model: model) }
    }

    private var content: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Channels").font(.title3.weight(.semibold))
                Spacer()
                if !model.channels.isEmpty {
                    Button("Edit") { managing = true }
                }
                Button {
                    Haptics.tap()
                    editing = TVChannel(name: "", number: "")
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title2)
                }
                .accessibilityLabel("Add channel")
            }
            .foregroundStyle(.primary)

            if model.channels.isEmpty {
                Spacer()
                Text("Add the channels you watch most, then tap one to switch to it.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.channels) { channel in
                            ChannelTile(channel: channel) { model.switchTo(channel) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

private struct ChannelTile: View {
    let channel: TVChannel
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Text(channel.number)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text(channel.displayName)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(Theme.controlMuted)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 80)
            .padding(.horizontal, 6)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Switch to \(channel.displayName), channel \(channel.number)")
    }
}

/// Adds a new channel or edits an existing one.
struct ChannelEditor: View {
    let model: RemoteViewModel
    @State private var draft: TVChannel
    @Environment(\.dismiss) private var dismiss

    init(model: RemoteViewModel, channel: TVChannel) {
        self.model = model
        _draft = State(initialValue: channel)
    }

    private var isNew: Bool { !model.channels.contains { $0.id == draft.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $draft.name)
                    TextField("Channel number", text: $draft.number)
                        .keyboardType(.numbersAndPunctuation)
                        .onChange(of: draft.number) { _, value in
                            let cleaned = String(value.filter { $0.isNumber || $0 == "." || $0 == "-" }.prefix(8))
                            if cleaned != value { draft.number = cleaned }
                        }
                } footer: {
                    Text("Use the number as you'd type it on your TV, like 7, 105 or 5.1. The remote types it and presses Enter.")
                }
            }
            .navigationTitle(isNew ? "New Channel" : "Edit Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                        model.saveChannel(draft)
                        dismiss()
                    }
                    .disabled(!TVChannel.isValid(number: draft.number))
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Lists all channels so they can be reordered, edited or deleted.
struct ChannelManager: View {
    let model: RemoteViewModel
    @State private var editing: TVChannel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.channels) { channel in
                    Button { editing = channel } label: {
                        HStack(spacing: 16) {
                            Text(channel.number)
                                .font(.headline)
                                .monospacedDigit()
                                .frame(width: 64, alignment: .leading)
                            Text(channel.displayName)
                            Spacer()
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .onDelete { offsets in
                    let doomed = offsets.map { model.channels[$0] }
                    doomed.forEach { model.deleteChannel($0) }
                }
                .onMove { model.moveChannels(from: $0, to: $1) }
            }
            .navigationTitle("Channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { ChannelEditor(model: model, channel: $0) }
            .overlay {
                if model.channels.isEmpty {
                    ContentUnavailableView("No channels", systemImage: "tv")
                }
            }
        }
    }
}
