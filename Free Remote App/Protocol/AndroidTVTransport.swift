import Foundation
import os

nonisolated enum TransportError: Error, LocalizedError {
    case notConnected

    var errorDescription: String? {
        switch self {
        case .notConnected: "Not connected to a TV."
        }
    }
}

/// Speaks the Android TV Remote v2 protocol (TCP 6466) to a paired TV.
actor AndroidTVTransport: TVTransport {
    static let port: UInt16 = 6466

    /// Feature flags sent in the handshake; the TV echoes the subset it supports.
    private let features = 622
    private let port: UInt16
    private let identityLabel: String

    /// `port` and `identityLabel` only differ from the defaults in tests against a fake TV.
    init(port: UInt16 = AndroidTVTransport.port, identityLabel: String = ClientIdentity.defaultLabel) {
        self.port = port
        self.identityLabel = identityLabel
    }

    private var connection: TLSConnection?
    private var readTask: Task<Void, Never>?
    private var stateHandler: (@Sendable (ConnectionState) -> Void)?
    private var volumeHandler: (@Sendable (VolumeState) -> Void)?

    func setStateHandler(_ handler: @escaping @Sendable (ConnectionState) -> Void) {
        stateHandler = handler
    }

    func setVolumeHandler(_ handler: @escaping @Sendable (VolumeState) -> Void) {
        volumeHandler = handler
    }

    func connect(to device: TVDevice) async throws {
        teardown()
        let identity = try ClientIdentity.loadOrCreate(label: identityLabel)
        let connection = TLSConnection(host: device.host, port: port, identity: identity)
        do {
            Log.remote.info("Connecting to \(device.host):\(self.port)")
            try await connection.start()
            // Handshake: answer the TV's configure and set-active messages.
            var active = false
            while !active {
                let message = try await connection.nextMessage(timeout: 8)
                active = handle(message, on: connection)
            }
        } catch {
            connection.cancel()
            throw error
        }

        self.connection = connection
        readTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await connection.nextMessage(timeout: nil)
                    await self?.process(message, on: connection)
                } catch {
                    await self?.connectionLost(connection)
                    return
                }
            }
        }
    }

    func disconnect() {
        teardown()
        stateHandler?(.disconnected)
    }

    func sendKey(code: Int) throws {
        guard let connection else { throw TransportError.notConnected }
        var message = ProtoWriter()
        message.message(10) { // remote_key_inject
            $0.varint(1, code)
            $0.varint(2, 3) // direction: short press
        }
        connection.send(message.data)
    }

    func launch(_ app: StreamingApp) throws {
        guard let connection else { throw TransportError.notConnected }
        var message = ProtoWriter()
        message.message(90) { $0.string(1, app.deepLink) } // remote_app_link_launch_request
        connection.send(message.data)
    }

    // MARK: - Message handling

    private func process(_ message: Data, on connection: TLSConnection) {
        _ = handle(message, on: connection)
    }

    /// Replies to protocol messages. Returns true once the TV has activated the session.
    private func handle(_ data: Data, on connection: TLSConnection) -> Bool {
        let fields = ProtoReader.parse(data)

        if fields.first(1) != nil { // remote_configure
            var reply = ProtoWriter()
            reply.message(1) { configure in
                configure.varint(1, features)
                configure.message(2) { info in
                    info.string(1, "iPhone")
                    info.string(2, "Apple")
                    info.varint(3, 1)
                    info.string(4, "1")
                    info.string(5, "ro.lightpro.FreeRemote")
                    info.string(6, "1.0.0")
                }
            }
            connection.send(reply.data)
        }

        if fields.first(2) != nil { // remote_set_active
            var reply = ProtoWriter()
            reply.message(2) { $0.varint(1, features) }
            connection.send(reply.data)
            return true
        }

        if let volume = fields.first(50)?.bytes { // remote_set_volume_level, sent whenever the volume changes
            let values = ProtoReader.parse(volume)
            let maximum = Int(values.first(6)?.varint ?? 0)
            if maximum > 0 {
                volumeHandler?(VolumeState(
                    level: Int(values.first(7)?.varint ?? 0),
                    maximum: maximum,
                    isMuted: (values.first(8)?.varint ?? 0) != 0
                ))
            }
        }

        if let ping = fields.first(8)?.bytes { // remote_ping_request
            let value = ProtoReader.parse(ping).first(1)?.varint ?? 0
            var reply = ProtoWriter()
            reply.message(9) { $0.varint(1, Int(value)) }
            connection.send(reply.data)
        }
        return false
    }

    private func connectionLost(_ lost: TLSConnection) {
        // Ignore stale notifications from a connection we already replaced.
        guard connection === lost else { return }
        teardown()
        stateHandler?(.disconnected)
    }

    private func teardown() {
        readTask?.cancel()
        readTask = nil
        connection?.cancel()
        connection = nil
    }
}
