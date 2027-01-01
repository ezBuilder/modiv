import CryptoKit
import Foundation

/// A narrowly scoped observation from an independent evaluator. The payload is
/// signed separately from a package, and its signing key must be configured by
/// the recipient rather than supplied by the package author.
public struct StoreSafetyEvidencePayload: Codable, Sendable, Equatable {
    public let moduleID: String
    public let moduleVersion: String
    public let buildSHA256: String
    public let platform: String
    public let scope: String
    public let issuedAt: Int64
    public let expiresAt: Int64
    public let noNetworkRequestsObserved: Bool

    public init(moduleID: String, moduleVersion: String, buildSHA256: String, platform: String,
                scope: String, issuedAt: Int64, expiresAt: Int64, noNetworkRequestsObserved: Bool) {
        self.moduleID = moduleID
        self.moduleVersion = moduleVersion
        self.buildSHA256 = buildSHA256
        self.platform = platform
        self.scope = scope
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.noNetworkRequestsObserved = noNetworkRequestsObserved
    }

    /// Stable bytes for the detached signature.
    public func signingData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public struct StoreSafetyEvidence: Codable, Sendable, Equatable {
    public let payload: StoreSafetyEvidencePayload
    public let signature: Data
    public init(payload: StoreSafetyEvidencePayload, signature: Data) {
        self.payload = payload
        self.signature = signature
    }
}

/// Presentation decisions are based on authenticated observations, never on
/// the scorecard bundled with a manifest. An empty trust list produces no badge.
public struct StoreSafetyPresentation: Sendable, Equatable {
    public static let networkScope = "network-observation-v1"
    public let showNetworkObservation: Bool

    public init(manifest: ModivManifest, buildSHA256: String, platform: String,
                evidence: StoreSafetyEvidence?, trustedPublicKeys: [Data], now: Date = Date()) {
        let validDigest = buildSHA256.range(of: #"^[0-9a-fA-F]{64}$"#, options: .regularExpression) != nil
        guard validDigest, !platform.isEmpty, let evidence else {
            showNetworkObservation = false
            return
        }
        let p = evidence.payload
        let seconds = now.timeIntervalSince1970
        let noDeclaredNetwork = !manifest.networkPolicy.allowOutbound &&
            !manifest.capabilities.contains(.netHTTPS) && !manifest.capabilities.contains(.netLANDiscovery) &&
            !manifest.capabilities.contains(.cliStatusProbe) && !manifest.capabilities.contains(.urlHandler)
        guard noDeclaredNetwork, p.moduleID == manifest.id, p.moduleVersion == manifest.version,
              p.buildSHA256.lowercased() == buildSHA256.lowercased(), p.platform == platform,
              p.scope == Self.networkScope, p.noNetworkRequestsObserved,
              Double(p.issuedAt) <= seconds, seconds < Double(p.expiresAt), p.issuedAt < p.expiresAt,
              let message = try? p.signingData() else {
            showNetworkObservation = false
            return
        }
        showNetworkObservation = trustedPublicKeys.contains { rawKey in
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else { return false }
            return key.isValidSignature(evidence.signature, for: message)
        }
    }
}
