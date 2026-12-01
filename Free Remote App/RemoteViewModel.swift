import SwiftUI

@MainActor
@Observable
final class RemoteViewModel {
    /// One shared instance, created when the app launches, so the Apple Watch can control the TV even
    /// when iOS starts the app in the background without showing any screen.
    static let shared = RemoteViewModel()

    private enum Command {
        case key(Int)
        case launch(StreamingApp)
        case channel(String)
    }

    private(set) var state: ConnectionState = .disconnected
    private(set) var selectedDevice: TVDevice?
    private(set) var pairedDevices: [TVDevice] = []
    /// Channels saved for the selected TV.
    private(set) var channels: [TVChannel] = []
    /// The TV's current volume, once it has reported it.
    private(set) var volume: VolumeState?
    /// Which apps appear in the shortcut row, and in what order.
    let apps = AppLibrary()
    /// Set when the user picked a TV that still needs pairing; drives the pairing sheet.
    var pairingDevice: TVDevice?

    let discovery = DeviceDiscovery()
    let watch = WatchBridge()

    private let store = DeviceStore()
    private let transport = AndroidTVTransport()
    private let commands: AsyncStream<Command>.Continuation
    private var connectTask: Task<Void, Never>?
    private var backgroundedAt: Date?

    init() {
        let (stream, continuation) = AsyncStream<Command>.makeStream()
        commands = continuation
        pairedDevices = store.pairedDevices

        installStateHandler()
        watch.onCommand = { [weak self] command in self?.handleWatch(command) }
        watch.start()
        // A single consumer keeps key presses strictly ordered.
        Task { [weak self] in
            for await command in stream {
                await self?.run(command)
            }
        }
    }

    // MARK: - Lifecycle

    func start() {
        discovery.start()
        guard selectedDevice == nil,
              let id = store.lastDeviceID,
              let device = pairedDevices.first(where: { $0.id == id }) else { return }
        selectedDevice = device
        reloadChannels()
        connect()
    }

    // MARK: - Apple Watch

    /// Everything the watch shows. Changes to it should be sent to the watch via `watch.publish`.
    var watchSnapshot: WatchSnapshot {
        let status: WatchSnapshot.Status = switch state {
        case .connected: .connected
        case .connecting: .connecting
        case .failed: .failed
        case .disconnected: .disconnected
        }
        return WatchSnapshot(
            tvName: selectedDevice?.name,
            status: status,
            volumePercent: volume?.percent,
            isMuted: volume?.isMuted ?? false,
            channels: channels.map { .init(id: $0.id.uuidString, name: $0.displayName, number: $0.number) },
            apps: apps.visibleApps.map { .init(id: $0.id, name: $0.name, symbol: $0.symbol) }
        )
    }

    private func handleWatch(_ command: WatchCommand) {
        // The watch can wake the app without any screen, so make sure the TV connection exists.
        start()
        if state != .connected, state != .connecting, selectedDevice != nil { connect() }

        switch command {
        case .key(let key):
            if let remoteKey = RemoteKey(rawValue: key.rawValue) { press(remoteKey) }
        case .channel(let id):
            if let channel = channels.first(where: { $0.id.uuidString == id }) { switchTo(channel) }
        case .launch(let id):
            if let app = apps.visibleApps.first(where: { $0.id == id }) { launch(app) }
        case .refresh:
            watch.publish(watchSnapshot)
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundedAt = Date()
        case .active:
            discovery.start()
            let wasAway = backgroundedAt.map { Date().timeIntervalSince($0) > 2 } ?? false
            backgroundedAt = nil
            guard selectedDevice != nil else { return }
            // The socket usually dies while suspended, so rebuild it after any real absence.
            if wasAway || state != .connected { connect(force: true) }
        default:
            break
        }
    }

    // MARK: - Device selection

    func select(_ device: TVDevice) {
        if pairedDevices.contains(where: { $0.id == device.id }) {
            selectedDevice = device
            store.lastDeviceID = device.id
            reloadChannels()
            connect(force: true)
        } else {
            pairingDevice = device
        }
    }

    func addManually(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        select(TVDevice(id: "manual-\(trimmed)", name: "TV (\(trimmed))", host: trimmed))
    }

    func pairingCompleted(_ device: TVDevice) {
        store.save(device)
        pairedDevices = store.pairedDevices
        pairingDevice = nil
        select(device)
    }

    func forget(_ device: TVDevice) {
        store.remove(device)
        pairedDevices = store.pairedDevices
        if selectedDevice?.id == device.id {
            selectedDevice = nil
            channels = []
            volume = nil
            connectTask?.cancel()
            Task { await transport.disconnect() }
            state = .disconnected
        }
    }

    func retry() {
        if selectedDevice != nil { connect(force: true) }
    }

    // MARK: - Sending

    func press(_ key: RemoteKey) {
        commands.yield(.key(key.rawValue))
    }

    func type(_ character: Character) {
        if let code = RemoteKey.keyCode(for: character) { commands.yield(.key(code)) }
    }

    func launch(_ app: StreamingApp) {
        commands.yield(.launch(app))
    }

    // MARK: - Channels

    /// Switches the TV to a saved channel by typing its number, then confirming.
    func switchTo(_ channel: TVChannel) {
        commands.yield(.channel(channel.number))
    }

    /// Adds a new channel, or replaces the one with the same id.
    func saveChannel(_ channel: TVChannel) {
        guard let deviceID = selectedDevice?.id else { return }
        if let index = channels.firstIndex(where: { $0.id == channel.id }) {
            channels[index] = channel
        } else {
            channels.append(channel)
        }
        store.saveChannels(channels, for: deviceID)
    }

    func deleteChannel(_ channel: TVChannel) {
        guard let deviceID = selectedDevice?.id else { return }
        channels.removeAll { $0.id == channel.id }
        store.saveChannels(channels, for: deviceID)
    }

    func moveChannels(from source: IndexSet, to destination: Int) {
        guard let deviceID = selectedDevice?.id else { return }
        channels.move(fromOffsets: source, toOffset: destination)
        store.saveChannels(channels, for: deviceID)
    }

    private func reloadChannels() {
        channels = selectedDevice.map { store.channels(for: $0.id) } ?? []
    }

    // MARK: - Connection

    /// All TVs the user can choose from: paired ones plus anything discovered nearby.
    var availableDevices: [TVDevice] {
        var devices = pairedDevices
        for found in discovery.devices where !devices.contains(where: { $0.id == found.id }) {
            devices.append(found)
        }
        return devices
    }

    func isPaired(_ device: TVDevice) -> Bool {
        pairedDevices.contains { $0.id == device.id }
    }

    private func connect(force: Bool = false) {
        guard var device = selectedDevice else { return }
        if !force, connectTask != nil, state == .connecting { return }
        connectTask?.cancel()

        // Bonjour knows the TV's current address even if DHCP has moved it.
        if let fresh = discovery.devices.first(where: { $0.id == device.id }), fresh.host != device.host {
            device.host = fresh.host
            selectedDevice = device
            if isPaired(device) { store.save(device); pairedDevices = store.pairedDevices }
        }

        state = .connecting
        let target = device
        connectTask = Task { [weak self] in
            do {
                try await self?.transport.connect(to: target)
                guard !Task.isCancelled else { return }
                self?.state = .connected
            } catch {
                guard !Task.isCancelled else { return }
                self?.volume = nil
                self?.state = .failed("Can't reach \(target.name). Make sure it's on and on the same Wi-Fi.")
            }
        }
    }

    private func installStateHandler() {
        let transport = transport
        let box = WeakBox(self)
        let handler: @Sendable (ConnectionState) -> Void = { state in
            Task { @MainActor in box.value?.handleTransportState(state) }
        }
        let volumeHandler: @Sendable (VolumeState) -> Void = { volume in
            Task { @MainActor in box.value?.volume = volume }
        }
        Task {
            await transport.setStateHandler(handler)
            await transport.setVolumeHandler(volumeHandler)
        }
    }

    private func handleTransportState(_ newState: ConnectionState) {
        // Only react to drops of an established connection, not to our own connect attempts.
        if newState == .disconnected, state == .connected {
            state = .disconnected
            volume = nil
            connect()
        }
    }

    private func run(_ command: Command) async {
        do {
            try await perform(command)
        } catch TransportError.notConnected {
            // Connection dropped since the last press: reconnect once and replay the command.
            connect(force: true)
            await connectTask?.value
            if state == .connected { try? await perform(command) }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func perform(_ command: Command) async throws {
        switch command {
        case .key(let code): try await transport.sendKey(code: code)
        case .launch(let app): try await transport.launch(app)
        case .channel(let number):
            // Type the number like a physical remote, with a short gap so the TV doesn't drop keys.
            for character in number {
                guard let code = RemoteKey.keyCode(for: character) else { continue }
                try await transport.sendKey(code: code)
                try await Task.sleep(for: .milliseconds(120))
            }
            try await transport.sendKey(code: RemoteKey.enter.rawValue)
        }
    }
}

/// Drives the on-screen pairing steps for one TV.
@MainActor
@Observable
final class PairingFlow {
    enum Phase: Equatable {
        case connecting
        case enterCode
        case verifying
        case failed(String)
    }

    let device: TVDevice
    private(set) var phase: Phase = .connecting
    private var session: PairingSession?

    init(device: TVDevice) {
        self.device = device
    }

    func start() async {
        session?.cancel()
        phase = .connecting
        do {
            let host = device.host
            let session = try await Task.detached { try PairingSession(host: host) }.value
            self.session = session
            try await session.begin()
            phase = .enterCode
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Returns true when the TV accepted the code.
    func submit(code: String) async -> Bool {
        guard let session else { return false }
        phase = .verifying
        do {
            try await session.finish(code: code)
            session.cancel()
            return true
        } catch {
            session.cancel()
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    func cancel() {
        session?.cancel()
    }
}
