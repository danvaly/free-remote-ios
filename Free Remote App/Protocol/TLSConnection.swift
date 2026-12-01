import Foundation
import Network
import os
import Security

nonisolated enum TLSError: Error, LocalizedError {
    case closed
    case timeout
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .closed: "The TV closed the connection."
        case .timeout: "The TV didn't respond."
        case .failed(let message): message
        }
    }
}

/// Holds the TV's certificate, captured on the TLS queue and read from async code.
nonisolated final class PeerCertificateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SecCertificate?

    var certificate: SecCertificate? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    /// Keeps the first certificate, which is the TV's own (leaf) certificate.
    func store(_ certificate: SecCertificate) {
        lock.lock(); defer { lock.unlock() }
        if stored == nil { stored = certificate }
    }
}

/// A TLS connection to the TV that exchanges varint-length-prefixed protobuf messages.
/// All mutable state lives on `queue`.
nonisolated final class TLSConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let peerBox: PeerCertificateBox

    private var buffer = Data()
    private var pending: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var waiterID = 0
    private var closed = false
    private var startContinuation: CheckedContinuation<Void, Error>?

    /// The certificate the TV presented during the handshake.
    var peerCertificate: SecCertificate? { peerBox.certificate }

    init(host: String, port: UInt16, identity: SecIdentity) {
        let queue = DispatchQueue(label: "FreeRemote.TLSConnection")
        let peerBox = PeerCertificateBox()

        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)

        // TVs present self-signed certificates, so trust is established by pairing, not by the chain.
        // This must be installed before the NWConnection is created: Network.framework snapshots the
        // TLS options at that point, and a later change is ignored (the handshake then fails with
        // CERTIFICATE_VERIFY_FAILED).
        sec_protocol_options_set_verify_block(options, { metadata, _, complete in
            sec_protocol_metadata_access_peer_certificate_chain(metadata) { certificate in
                peerBox.store(sec_certificate_copy_ref(certificate).takeRetainedValue())
            }
            complete(true)
        }, queue)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10

        self.queue = queue
        self.peerBox = peerBox
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 6466,
            using: NWParameters(tls: tls, tcp: tcp)
        )
    }

    /// Opens the connection and waits for the TLS handshake to finish.
    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            // State updates arrive on `queue`, so a plain flag is safe; it only guards against double resume.
            startContinuation = continuation
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Log.pairing.debug("Connection state: \(String(describing: state))")
                switch state {
                case .ready:
                    self.resumeStart(with: nil)
                    self.receiveNext()
                case .waiting(let error), .failed(let error):
                    self.resumeStart(with: TLSError.failed(error.localizedDescription))
                    self.connection.cancel()
                    self.markClosed()
                case .cancelled:
                    self.resumeStart(with: TLSError.closed)
                    self.markClosed()
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    func cancel() {
        connection.cancel()
    }

    /// Sends one message with its varint length prefix.
    func send(_ payload: Data) {
        let framed = Varint.encode(UInt64(payload.count)) + payload
        connection.send(content: framed, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.connection.cancel() }
        })
    }

    /// Waits for the next message. Pass `nil` to wait indefinitely.
    func nextMessage(timeout: TimeInterval? = 10) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if !self.pending.isEmpty {
                    continuation.resume(returning: self.pending.removeFirst())
                } else if self.closed {
                    continuation.resume(throwing: TLSError.closed)
                } else {
                    self.waiterID += 1
                    let id = self.waiterID
                    self.waiter = continuation
                    if let timeout {
                        self.queue.asyncAfter(deadline: .now() + timeout) {
                            guard self.waiterID == id, let waiting = self.waiter else { return }
                            self.waiter = nil
                            waiting.resume(throwing: TLSError.timeout)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Queue-confined helpers

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.drainBuffer()
            }
            if isComplete || error != nil {
                self.markClosed()
            } else {
                self.receiveNext()
            }
        }
    }

    private func drainBuffer() {
        while true {
            let bytes = [UInt8](buffer.prefix(10))
            guard let (length, headerSize) = Varint.decode(bytes), buffer.count >= headerSize + Int(length) else { return }
            let message = Data(buffer.dropFirst(headerSize).prefix(Int(length)))
            buffer = Data(buffer.dropFirst(headerSize + Int(length)))
            if let waiting = waiter {
                waiter = nil
                waiting.resume(returning: message)
            } else {
                pending.append(message)
            }
        }
    }

    private func resumeStart(with error: Error?) {
        guard let continuation = startContinuation else { return }
        startContinuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    private func markClosed() {
        closed = true
        if let waiting = waiter {
            waiter = nil
            waiting.resume(throwing: TLSError.closed)
        }
    }
}
