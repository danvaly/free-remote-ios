import SwiftUI

/// The three areas of the app, shown as a pill bar at the bottom.
enum RemoteTab: String, CaseIterable, Identifiable {
    case remote = "Remote"
    case apps = "Apps"
    case channels = "Channels"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .remote: "appletvremote.gen4.fill"
        case .apps: "square.grid.2x2.fill"
        case .channels: "list.number"
        }
    }
}

struct ContentView: View {
    @State private var model = RemoteViewModel.shared
    @State private var tab: RemoteTab = .remote
    @State private var showingSettings = false
    @State private var showingKeyboard = false
    @State private var showingAddByIP = false
    @State private var manualAddress = ""
    @AppStorage("controlStyle") private var controlStyle: ControlStyle = .touchpad
    @Namespace private var tabSelection
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 16) {
            header
            Group {
                switch tab {
                case .remote: remoteTab
                case .apps: appsTab
                case .channels: ChannelsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            tabBar
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .task { model.start() }
        .onChange(of: model.watchSnapshot, initial: true) { _, snapshot in model.watch.publish(snapshot) }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
        .sheet(isPresented: $showingSettings) { SettingsView(model: model) }
        .sheet(isPresented: $showingKeyboard) { KeyboardSheet(model: model) }
        .sheet(item: $model.pairingDevice) { device in PairingView(model: model, device: device) }
        .alert("Add TV by IP address", isPresented: $showingAddByIP) {
            TextField("192.168.1.20", text: $manualAddress)
                .keyboardType(.numbersAndPunctuation)
            Button("Add") { model.addManually(address: manualAddress); manualAddress = "" }
            Button("Cancel", role: .cancel) { manualAddress = "" }
        } message: {
            Text("Find the address in your TV's Wi-Fi settings.")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                model.press(.power)
            } label: {
                Image(systemName: "power")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.red)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Power")

            deviceMenu

            Button { showingSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.title2)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Settings")
        }
    }

    private var deviceMenu: some View {
        Menu {
            ForEach(model.availableDevices) { device in
                Button {
                    model.select(device)
                } label: {
                    if device.id == model.selectedDevice?.id {
                        Label(device.name, systemImage: "checkmark")
                    } else if model.isPaired(device) {
                        Text(device.name)
                    } else {
                        Text("\(device.name) — pair")
                    }
                }
            }
            if model.availableDevices.isEmpty {
                Text("Searching for TVs…")
            }
            Divider()
            Button("Add TV by IP address…", systemImage: "plus") { showingAddByIP = true }
            Button("Search again", systemImage: "arrow.clockwise") { model.discovery.restart() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "tv")
                Text(model.selectedDevice?.name ?? "Select TV")
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Circle().fill(statusColor).frame(width: 9, height: 9)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Theme.pillText)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .background(Theme.pill, in: Capsule())
        }
        .accessibilityLabel("TV: \(model.selectedDevice?.name ?? "none selected")")
        .accessibilityValue(statusDescription)
    }

    private var statusColor: Color {
        switch model.state {
        case .connected: .green
        case .connecting: .orange
        case .failed: .red
        case .disconnected: .gray
        }
    }

    private var statusDescription: String {
        switch model.state {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .failed: "Connection failed"
        case .disconnected: "Not connected"
        }
    }

    // MARK: - Remote tab

    private var remoteTab: some View {
        VStack(spacing: 14) {
            Picker("Control style", selection: $controlStyle) {
                ForEach(ControlStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)
            .onChange(of: controlStyle) { _, _ in Haptics.tap() }

            // The pad takes whatever height is left, so smaller phones still fit everything.
            Group {
                switch controlStyle {
                case .touchpad: TrackpadView(model: model)
                case .dpad: DPadView(model: model)
                }
            }
            .frame(minHeight: 150, maxHeight: 270)

            HStack {
                CircleButton(symbol: "arrow.uturn.backward", label: "Back") { model.press(.back) }
                Spacer()
                CircleButton(symbol: "house", label: "Home") { model.press(.home) }
                Spacer()
                CircleButton(symbol: "line.3.horizontal", label: "Menu") { model.press(.menu) }
            }

            HStack {
                RockerView(top: "plus", label: "VOL", bottom: "minus",
                           valueText: model.volume.map { $0.isMuted ? "Mute" : "\($0.percent)%" },
                           fill: model.volume?.fraction,
                           isMuted: model.volume?.isMuted ?? false,
                           up: { model.press(.volumeUp) }, down: { model.press(.volumeDown) })
                Spacer()
                CircleButton(symbol: "speaker.slash", label: "Mute") { model.press(.mute) }
                Spacer()
                RockerView(top: "chevron.up", label: "CH", bottom: "chevron.down",
                           up: { model.press(.channelUp) }, down: { model.press(.channelDown) })
            }

            HStack(spacing: 10) {
                PillButton(symbol: "keyboard", label: "Keyboard") { showingKeyboard = true }
                PillButton(symbol: "info", label: "Info") { model.press(.info) }
                PillButton(symbol: "list.bullet.rectangle", label: "Guide") { model.press(.guide) }
                PillButton(symbol: "stop.fill", label: "Stop") { model.press(.stop) }
            }
            HStack(spacing: 10) {
                PillButton(symbol: "backward.fill", label: "Rewind") { model.press(.rewind) }
                PillButton(symbol: "playpause.fill", label: "Play or pause") { model.press(.playPause) }
                PillButton(symbol: "forward.fill", label: "Fast forward") { model.press(.fastForward) }
                PillButton(symbol: "forward.end.fill", label: "Next") { model.press(.next) }
            }
        }
    }

    // MARK: - Apps tab

    private var appsTab: some View {
        ScrollView {
            if model.apps.visibleApps.isEmpty {
                VStack(spacing: 12) {
                    Text("No apps are shown yet.").foregroundStyle(.secondary)
                    Button("Choose apps") { showingSettings = true }.buttonStyle(.borderedProminent)
                }
                .padding(.top, 60)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16)], spacing: 20) {
                    ForEach(model.apps.visibleApps) { app in
                        Button {
                            Haptics.tap()
                            model.launch(app)
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: app.symbol)
                                    .font(.system(size: 32))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 88)
                                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 24))
                                Text(app.name)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("Open \(app.name)")
                    }
                }
                .padding(.top, 4)
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Tab bar

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(RemoteTab.allCases) { item in
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.25)) { tab = item }
                } label: {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(tab == item ? Color.white : Color.secondary)
                        .frame(width: 78, height: 48)
                        .background {
                            if tab == item {
                                Capsule().fill(Theme.control).matchedGeometryEffect(id: "tab", in: tabSelection)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Theme.tabTrack, in: Capsule())
    }
}

#Preview {
    ContentView()
}
