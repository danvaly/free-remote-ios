import SwiftUI

struct ContentView: View {
    @State private var model = RemoteViewModel()
    @State private var showingSettings = false
    @State private var showingKeyboard = false
    @State private var showingAddByIP = false
    @State private var manualAddress = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 22) {
            header
            appShortcuts
            pages
            controls
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.11).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { model.start() }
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
        HStack {
            Button { showingSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title)
            }
            .accessibilityLabel("Settings")
            Spacer()
            deviceMenu
            Spacer()
            Button { model.press(.power); Haptics.tap() } label: {
                Image(systemName: "power").font(.title.weight(.medium)).foregroundStyle(.green)
            }
            .accessibilityLabel("Power")
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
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
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 10, height: 10)
                Text(model.selectedDevice?.name ?? "Select TV")
                    .font(.title2.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "arrowtriangle.down.fill").font(.caption)
            }
            .foregroundStyle(.white)
        }
        .accessibilityLabel("TV: \(model.selectedDevice?.name ?? "none selected")")
    }

    private var statusColor: Color {
        switch model.state {
        case .connected: .green
        case .connecting: .orange
        case .failed: .red
        case .disconnected: .gray
        }
    }

    // MARK: - App shortcuts

    private var appShortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(StreamingApp.defaults) { app in
                    Button {
                        Haptics.tap()
                        model.launch(app)
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: app.symbol)
                                .font(.system(size: 34))
                                .foregroundStyle(.white)
                                .frame(width: 76, height: 76)
                                .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 18))
                            Text(app.name).font(.footnote).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(app.name)")
                }
            }
        }
    }

    // MARK: - Pages

    private var pages: some View {
        TabView {
            TrackpadView(model: model).padding(.bottom, 28)
            MediaPage(model: model).padding(.bottom, 28)
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(alignment: .center, spacing: 14) {
            RockerView(top: "plus", label: "VOL", bottom: "minus",
                       up: { model.press(.volumeUp) }, down: { model.press(.volumeDown) })
            Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    CircleButton(symbol: "keyboard", label: "Keyboard") { showingKeyboard = true }
                    CircleButton(symbol: "house", label: "Home") { model.press(.home) }
                    CircleButton(symbol: "line.3.horizontal", label: "Menu") { model.press(.menu) }
                }
                GridRow {
                    CircleButton(symbol: "speaker.slash", label: "Mute") { model.press(.mute) }
                    CircleButton(symbol: "playpause", label: "Play or pause") { model.press(.playPause) }
                    CircleButton(symbol: "arrow.uturn.backward", label: "Back") { model.press(.back) }
                }
            }
            RockerView(top: "chevron.up", label: "CH", bottom: "chevron.down",
                       up: { model.press(.channelUp) }, down: { model.press(.channelDown) })
        }
    }
}

#Preview {
    ContentView()
}
