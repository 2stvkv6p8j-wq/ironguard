import CryptoKit
import Foundation

/// Server-signed JSON. The signature covers the exact UTF-8 bytes of `payload_json`;
/// the payload is decoded from those bytes only after verification (never from a
/// side copy), because JSON re-serialisation is not byte-stable across platforms.
public struct SignedEnvelope: Codable, Sendable, Hashable {
    public let payloadJSON: String
    public let sigB64: String
    public let alg: String

    enum CodingKeys: String, CodingKey {
        case payloadJSON = "payload_json"
        case sigB64 = "sig_b64"
        case alg
    }

    public init(payloadJSON: String, sigB64: String, alg: String = "Ed25519") {
        self.payloadJSON = payloadJSON
        self.sigB64 = sigB64
        self.alg = alg
    }

    public enum Failure: Error, Equatable { case unsupportedAlgorithm, badSignature, untrustedKey, malformed }

    /// Verify against any of the pinned keys, then decode.
    public func verified<T: Decodable>(_ type: T.Type, keys: [TrustedKey]) throws -> T {
        guard alg == "Ed25519" else { throw Failure.unsupportedAlgorithm }
        guard let sig = Data(base64Encoded: sigB64) else { throw Failure.malformed }
        let bytes = Data(payloadJSON.utf8)
        guard keys.contains(where: { $0.key.isValidSignature(sig, for: bytes) }) else { throw Failure.badSignature }
        do { return try JSONDecoder().decode(T.self, from: bytes) } catch { throw Failure.malformed }
    }
}

/// A pinned Ed25519 public key shipped in the app bundle (supports rotation: ship N+1 before use).
public struct TrustedKey: Sendable {
    public let kid: String
    public let key: Curve25519.Signing.PublicKey

    public init(kid: String, rawBase64: String) throws {
        guard let raw = Data(base64Encoded: rawBase64) else { throw SignedEnvelope.Failure.malformed }
        self.kid = kid
        self.key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
    }

    /// kid = first 16 hex chars of SHA-256(raw key), as produced by the pipeline's `key_id`.
    public var computedKid: String {
        SHA256.hash(data: key.rawRepresentation).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }
}

/// The pipeline release manifest envelope: signature over `canonical_b64` bytes.
public struct ManifestEnvelope: Codable, Sendable {
    public struct Signature: Codable, Sendable { public let alg: String; public let kid: String; public let sig_b64: String }
    public let canonical_b64: String
    public let signatures: [Signature]

    public func verifiedBytes(keys: [TrustedKey]) throws -> Data {
        guard let bytes = Data(base64Encoded: canonical_b64) else { throw SignedEnvelope.Failure.malformed }
        for s in signatures where s.alg == "Ed25519" {
            guard let k = keys.first(where: { $0.kid == s.kid }), let sig = Data(base64Encoded: s.sig_b64) else { continue }
            if k.key.isValidSignature(sig, for: bytes) { return bytes }
        }
        throw SignedEnvelope.Failure.untrustedKey
    }
}
