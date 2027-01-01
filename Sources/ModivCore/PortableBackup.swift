import Foundation
import CryptoKit
import CommonCrypto

/// A password-protected, authenticated archive independent of the installation Keychain.
public enum PortableBackup {
    private struct Envelope: Codable {
        let version: Int
        let salt: Data
        let sealed: Data
    }

    private static func key(secret: String, salt: Data) throws -> SymmetricKey {
        guard !secret.isEmpty else { throw VaultError.ioError("A recovery secret is required.") }
        var result = Data(count: 32)
        let password = Array(secret.utf8)
        let status = result.withUnsafeMutableBytes { output in
            salt.withUnsafeBytes { saltBytes in
                password.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), password.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                        output.baseAddress?.assumingMemoryBound(to: UInt8.self), output.count)
                }
            }
        }
        guard status == kCCSuccess else { throw VaultError.ioError("Could not derive backup key.") }
        return SymmetricKey(data: result)
    }

    static func seal(_ data: Data, secret: String) throws -> Data {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let sealed = try AES.GCM.seal(data, using: key(secret: secret, salt: salt))
        guard let combined = sealed.combined else { throw VaultError.ioError("Could not encrypt backup.") }
        return try JSONEncoder().encode(Envelope(version: 1, salt: salt, sealed: combined))
    }

    public static func open(_ data: Data, secret: String) throws -> Data {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.version == 1, envelope.salt.count == 16 else {
            throw VaultError.ioError("Unsupported backup format.")
        }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed),
                                using: key(secret: secret, salt: envelope.salt))
    }
}
