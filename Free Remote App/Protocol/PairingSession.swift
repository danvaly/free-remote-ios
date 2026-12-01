import CryptoKit
import Foundation
import os
@preconcurrency import Security

nonisolated enum PairingError: Error, LocalizedError {
    case rejected
    case invalidCode
    case missingCertificate
    case cannotConnect(String)
    case noReply

    var errorDescription: String? {
        switch self {
        case .cannotConnect(let detail): "Couldn't reach the TV for pairing. Make sure it's on and on the same Wi-Fi, and that Local Network access is allowed for Free Remote in Settings. (\(detail))"
        case .noReply: "The TV didn't answer. Wake it up and try again."
        case .rejected: "The TV rejected the pairing request."
        case .invalidCode: "That code doesn't match. Check the code on your TV and try again."
        case .missingCertificate: "Couldn't read the TV's security certificate."
        }
    }
}

/// Runs the Android TV Remote v2 pairing handshake (TCP 6467).
/// Call `begin()` — the TV then shows a 6-character code — and finish with `finish(code:)`.
nonisolated final class PairingSession: Sendable {
    static let port: UInt16 = 6467

    private let connection: TLSConnection
    private let identity: SecIdentity

    /// `port` and `identityLabel` only differ from the defaults in tests against a fake TV.
    init(host: String, port: UInt16 = PairingSession.port, identityLabel: String = ClientIdentity.defaultLabel) throws {
        identity = try ClientIdentity.loadOrCreate(label: identityLabel)
        connection = TLSConnection(host: host, port: port, identity: identity)
    }

    /// Connects and negotiates until the TV displays the pairing code.
    func begin() async throws {
        Log.pairing.info("Connecting to TV for pairing")
        do {
            try await connection.start()
        } catch {
            Log.pairing.error("TLS connection failed: \(error.localizedDescription)")
            throw PairingError.cannotConnect(error.localizedDescription)
        }
        Log.pairing.info("TLS connected; sending pairing request")

        send { writer in
            writer.message(10) {
                $0.string(1, "atvremote")
                $0.string(2, "Free Remote")
            }
        }
        try await expect(field: 11)

        send { writer in
            writer.message(20) { option in
                option.message(1) { // input encoding: hexadecimal, 6 symbols
                    $0.varint(1, 3)
                    $0.varint(2, 6)
                }
                option.varint(3, 1) // preferred role: input
            }
        }
        try await expect(field: 20)

        send { writer in
            writer.message(30) { configuration in
                configuration.message(1) {
                    $0.varint(1, 3)
                    $0.varint(2, 6)
                }
                configuration.varint(2, 1) // client role: input
            }
        }
        try await expect(field: 31)
        Log.pairing.info("TV is showing the pairing code")
    }

    /// Verifies the code the user read from the TV and completes pairing.
    func finish(code: String) async throws {
        let cleaned = code.trimmingCharacters(in: .whitespaces)
        guard cleaned.count == 6, let codeBytes = Self.hexBytes(cleaned) else { throw PairingError.invalidCode }

        guard let serverCertificate = connection.peerCertificate,
              let server = RSAPublicNumbers(certificate: serverCertificate),
              let clientCertificate = Self.clientCertificate(identity),
              let client = RSAPublicNumbers(certificate: clientCertificate) else {
            throw PairingError.missingCertificate
        }

        var hash = SHA256()
        hash.update(data: client.modulus)
        hash.update(data: client.exponent)
        hash.update(data: server.modulus)
        hash.update(data: server.exponent)
        hash.update(data: Data(codeBytes.dropFirst()))
        let secret = Data(hash.finalize())

        // The first code byte is a checksum of the hash, so typos are caught locally.
        guard secret.first == codeBytes.first else { throw PairingError.invalidCode }

        send { $0.message(40) { $0.bytes(1, secret) } }
        try await expect(field: 41)
        Log.pairing.info("Pairing succeeded")
    }

    func cancel() {
        connection.cancel()
    }

    // MARK: - Helpers

    private func send(_ build: (inout ProtoWriter) -> Void) {
        var writer = ProtoWriter()
        writer.varint(1, 2)   // protocol version
        writer.varint(2, 200) // status: OK
        build(&writer)
        connection.send(writer.data)
    }

    /// Waits for a message containing `field`, failing if the TV reports an error status.
    private func expect(field: Int) async throws {
        let message: Data
        do {
            message = try await connection.nextMessage(timeout: 15)
        } catch {
            Log.pairing.error("No reply while waiting for field \(field): \(error.localizedDescription)")
            throw PairingError.noReply
        }
        let fields = ProtoReader.parse(message)
        if let status = fields.first(2)?.varint, status != 200 {
            Log.pairing.error("TV answered with status \(status) while waiting for field \(field)")
            throw PairingError.rejected
        }
        guard fields.first(field) != nil else {
            Log.pairing.error("Unexpected reply while waiting for field \(field): \(fields.map(\.number))")
            throw PairingError.rejected
        }
    }

    private static func hexBytes(_ string: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2)
            guard let byte = UInt8(string[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private static func clientCertificate(_ identity: SecIdentity) -> SecCertificate? {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return certificate
    }
}
