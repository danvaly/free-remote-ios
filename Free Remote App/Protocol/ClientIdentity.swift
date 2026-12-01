import Foundation
import os
import Security

/// Minimal DER encoder used to build the self-signed client certificate.
nonisolated enum DER {
    static func length(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var bytes: [UInt8] = []
        var value = n
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        Data([tag]) + length(content.count) + content
    }

    static func sequence(_ parts: Data...) -> Data {
        tlv(0x30, parts.reduce(Data(), +))
    }

    /// Positive INTEGER from big-endian magnitude bytes.
    static func integer(_ magnitude: Data) -> Data {
        var bytes = [UInt8](magnitude)
        while bytes.count > 1, bytes[0] == 0 { bytes.removeFirst() }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, Data(bytes))
    }
}

nonisolated enum ClientIdentityError: Error, LocalizedError {
    case keyGeneration(String)
    case certificate
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keyGeneration(let detail): "Couldn't create the app's security key (\(detail))."
        case .certificate: "Couldn't create the app's security certificate."
        case .keychain(let status): "Couldn't save the app's security certificate (keychain error \(status))."
        }
    }
}

/// Creates (once) and loads the self-signed identity the app uses as its TLS client certificate.
/// The TV remembers this certificate after pairing, so it must persist in the keychain.
nonisolated enum ClientIdentity {
    static let defaultLabel = "FreeRemote.ClientIdentity"

    /// `label` only differs from the default in tests, which need a second identity for a fake TV.
    static func loadOrCreate(label: String = defaultLabel) throws -> SecIdentity {
        if let existing = findIdentity(label: label) { return existing }
        try create(label: label)
        guard let created = findIdentity(label: label) else {
            Log.pairing.error("Identity was saved but could not be found again in the keychain")
            throw ClientIdentityError.certificate
        }
        return created
    }

    /// Removes the identity so the next launch creates a fresh one (all TVs must be re-paired).
    static func reset(label: String = defaultLabel) {
        for cls in [kSecClassIdentity, kSecClassCertificate, kSecClassKey] {
            SecItemDelete([kSecClass: cls, kSecAttrLabel: label] as CFDictionary)
        }
    }

    private static func findIdentity(label: String) -> SecIdentity? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassIdentity,
            kSecAttrLabel: label,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnRef: true
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return (item as! SecIdentity)
    }

    private static func create(label: String) throws {
        reset(label: label)
        Log.pairing.info("Creating client identity")
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: Data("ro.lightpro.FreeRemote.\(label)".utf8),
                kSecAttrLabel: label
            ] as [CFString: Any]
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw ClientIdentityError.keyGeneration(error?.takeRetainedValue().localizedDescription ?? "unknown")
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let publicDER = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw ClientIdentityError.keyGeneration("public key unavailable")
        }

        let certificateData = try buildCertificate(publicKeyDER: publicDER, privateKey: privateKey)
        guard let certificate = SecCertificateCreateWithData(nil, certificateData as CFData) else {
            throw ClientIdentityError.certificate
        }
        let status = SecItemAdd([
            kSecClass: kSecClassCertificate,
            kSecValueRef: certificate,
            kSecAttrLabel: label
        ] as CFDictionary, nil)
        guard status == errSecSuccess else { throw ClientIdentityError.keychain(status) }
    }

    private static func buildCertificate(publicKeyDER: Data, privateKey: SecKey) throws -> Data {
        let sha256WithRSA = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B])
        let rsaEncryption = Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
        let commonName = Data([0x06, 0x03, 0x55, 0x04, 0x03])
        let null = Data([0x05, 0x00])

        let algorithm = DER.sequence(sha256WithRSA, null)
        let name = DER.sequence(DER.tlv(0x31, DER.sequence(commonName, DER.tlv(0x0C, Data("Free Remote".utf8)))))
        let validity = DER.sequence(
            DER.tlv(0x17, Data("240101000000Z".utf8)),
            DER.tlv(0x17, Data("491231235959Z".utf8))
        )
        let spki = DER.sequence(
            DER.sequence(rsaEncryption, null),
            DER.tlv(0x03, Data([0x00]) + publicKeyDER)
        )
        var serial = Data(count: 8)
        _ = serial.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 8, $0.baseAddress!) }
        serial[0] &= 0x7F

        let tbs = DER.sequence(
            Data([0xA0, 0x03, 0x02, 0x01, 0x02]), // version: v3
            DER.integer(serial),
            algorithm,
            name,
            validity,
            name,
            spki
        )

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey, .rsaSignatureMessagePKCS1v15SHA256, tbs as CFData, &error
        ) as Data? else {
            throw ClientIdentityError.certificate
        }
        return DER.sequence(tbs, algorithm, DER.tlv(0x03, Data([0x00]) + signature))
    }
}

/// RSA modulus and exponent as big-endian bytes without leading zeros; the pairing secret hashes these.
nonisolated struct RSAPublicNumbers {
    let modulus: Data
    let exponent: Data

    init?(certificate: SecCertificate) {
        guard let key = SecCertificateCopyKey(certificate),
              let pkcs1 = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        self.init(pkcs1: pkcs1)
    }

    /// Parses a PKCS#1 `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`.
    init?(pkcs1: Data) {
        let bytes = [UInt8](pkcs1)
        var offset = 0

        func readHeader(expecting tag: UInt8) -> Int? {
            guard offset < bytes.count, bytes[offset] == tag else { return nil }
            offset += 1
            guard offset < bytes.count else { return nil }
            var length = Int(bytes[offset])
            offset += 1
            if length & 0x80 != 0 {
                let count = length & 0x7F
                guard count > 0, count <= 4, offset + count <= bytes.count else { return nil }
                length = 0
                for _ in 0..<count { length = length << 8 | Int(bytes[offset]); offset += 1 }
            }
            return length
        }

        func readInteger() -> Data? {
            guard let length = readHeader(expecting: 0x02), offset + length <= bytes.count else { return nil }
            var value = Array(bytes[offset..<offset + length])
            offset += length
            while value.count > 1, value[0] == 0 { value.removeFirst() }
            return Data(value)
        }

        guard readHeader(expecting: 0x30) != nil,
              let modulus = readInteger(),
              let exponent = readInteger() else { return nil }
        self.modulus = modulus
        self.exponent = exponent
    }
}
