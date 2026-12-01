import CryptoKit
import Foundation
@preconcurrency import Security

nonisolated enum PairingError: Error, LocalizedError {
    case rejected
    case invalidCode
    case missingCertificate

    var errorDescription: String? {
        switch self {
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

    init(host: String) throws {
        identity = try ClientIdentity.loadOrCreate()
        connection = TLSConnection(host: host, port: Self.port, identity: identity)
    }

    /// Connects and negotiates until the TV displays the pairing code.
    func begin() async throws {
        try await connection.start()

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
        let message = try await connection.nextMessage(timeout: 15)
        let fields = ProtoReader.parse(message)
        if let status = fields.first(2)?.varint, status != 200 { throw PairingError.rejected }
        guard fields.first(field) != nil else { throw PairingError.rejected }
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
