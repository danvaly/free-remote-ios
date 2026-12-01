import SwiftUI

@MainActor
@Observable
final class RemoteViewModel {
    private enum Command {
        case key(Int)
        case launch(StreamingApp)
    }

    private(set) var state: ConnectionState = .disconnected
    private(set) var selectedDevice: TVDevice?
    private(set) var pairedDevices: [TVDevice] = []
    /// Set when the user picked a TV that still needs pairing; drives the pairing sheet.
    var pairingDevice: TVDevice?

    let discovery = DeviceDiscovery()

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
        connect()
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
        Task { await transport.setStateHandler(handler) }
    }

    private func handleTransportState(_ newState: ConnectionState) {
        // Only react to drops of an established connection, not to our own connect attempts.
        if newState == .disconnected, state == .connected {
            state = .disconnected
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
