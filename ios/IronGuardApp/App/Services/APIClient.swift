import CryptoKit
import Foundation
import IGCore
import ProtectionCore
import BackupCore

/// Device key held in the Secure Enclave. The private key never leaves the chip; the
/// Keychain stores only the enclave's wrapped blob, which is useless on another device.
struct DeviceIdentity: Sendable {
    let sign: @Sendable (Data) throws -> Data      // DER ECDSA-SHA256
    let publicKeyX963: Data

    static func loadOrCreate() throws -> DeviceIdentity {
        if SecureEnclave.isAvailable {
            let key: SecureEnclave.P256.Signing.PrivateKey
            if let blob = Keychain.get(.deviceKey) {
                key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob)
            } else {
                key = try SecureEnclave.P256.Signing.PrivateKey()
                try Keychain.set(key.dataRepresentation, .deviceKey)
            }
            return DeviceIdentity(sign: { try key.signature(for: $0).derRepresentation }, publicKeyX963: key.publicKey.x963Representation)
        }
        #if targetEnvironment(simulator)
        // Simulator only: software key (the enclave is not available there).
        let key: P256.Signing.PrivateKey
        if let raw = Keychain.get(.deviceKey), let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) { key = k }
        else { key = P256.Signing.PrivateKey(); try Keychain.set(key.rawRepresentation, .deviceKey) }
        return DeviceIdentity(sign: { try key.signature(for: $0).derRepresentation }, publicKeyX963: key.publicKey.x963Representation)
        #else
        throw APIError.noSecureEnclave
        #endif
    }
}

enum APIError: Error, Equatable {
    case notConfigured, noSecureEnclave, offline, http(Int, String), badResponse, untrusted
}

/// Signed-request client for the IronGuard control plane (backend/control-plane).
/// canonical = METHOD\nPATH?QUERY\nTIMESTAMP\nNONCE\nhex(sha256(body))
actor APIClient {
    let base: URL?
    private let identity: DeviceIdentity
    private(set) var deviceID: String?
    private let session: URLSession
    let serverKeys: [TrustedKey]
    let policyKeys: [TrustedKey]

    init(identity: DeviceIdentity, deviceID: String?) {
        let info = Bundle.main.infoDictionary ?? [:]
        let s = (info["IGAPIBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        self.base = s.hasPrefix("https://") ? URL(string: s) : nil
        self.identity = identity
        self.deviceID = deviceID
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        self.session = URLSession(configuration: cfg)
        // Comma-separated lists allow key rotation: ship the next key alongside the current one
        // (docs/OPERATIONS.md). KIDs and keys pair up by position.
        func key(_ kid: String, _ b64: String) -> [TrustedKey] {
            func parts(_ k: String) -> [String] {
                ((info[k] as? String) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            return zip(parts(kid), parts(b64)).compactMap { try? TrustedKey(kid: $0, rawBase64: $1) }
        }
        self.serverKeys = key("IGServerKeyKID", "IGServerKeyB64")
        self.policyKeys = key("IGPolicyKeyKID", "IGPolicyKeyB64")
    }

    var isConfigured: Bool { base != nil && !serverKeys.isEmpty }

    // MARK: transport

    func request(_ method: String, _ path: String, query: String? = nil, body: Data? = nil,
                 extraHeaders: [String: String] = [:], anonymous: Bool = false) async throws -> (Data, HTTPURLResponse) {
        guard let base else { throw APIError.notConfigured }
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQuery = query
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        let payload = body ?? Data()
        if body != nil { req.httpBody = payload; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if !anonymous {
            let ts = String(Int(Date().timeIntervalSince1970))
            let nonce = Self.nonce()
            let pq = path + (query.map { "?" + $0 } ?? "")
            let canonical = [method.uppercased(), pq, ts, nonce, SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()]
                .joined(separator: "\n")
            let sig = try identity.sign(Data(canonical.utf8)).base64EncodedString()
            req.setValue(deviceID ?? "new", forHTTPHeaderField: "X-IG-Device")
            req.setValue(ts, forHTTPHeaderField: "X-IG-Timestamp")
            req.setValue(nonce, forHTTPHeaderField: "X-IG-Nonce")
            req.setValue(sig, forHTTPHeaderField: "X-IG-Signature")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch { throw APIError.offline }
        guard let http = resp as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode >= 400 && http.statusCode != 304 {
            let code = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? "http_\(http.statusCode)"
            throw APIError.http(http.statusCode, code)
        }
        return (data, http)
    }

    private static func nonce() -> String {
        var b = [UInt8](repeating: 0, count: 18)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return Data(b).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func json(_ obj: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) }

    /// Signed server documents: verify the exact bytes, then decode from them.
    private func envelope(_ data: Data) throws -> SignedEnvelope {
        struct Wire: Decodable { let payload_json: String; let sig_b64: String; let alg: String }
        let w = try JSONDecoder().decode(Wire.self, from: data)
        return SignedEnvelope(payloadJSON: w.payload_json, sigB64: w.sig_b64, alg: w.alg)
    }

    // MARK: endpoints

    func register(locale: String) async throws -> String {
        let body = try json(["public_key_b64": identity.publicKeyX963.base64EncodedString(), "role": "protected", "locale": locale])
        do {
            let (d, _) = try await request("POST", "/v1/devices", body: body)
            let id = try JSONDecoder().decode([String: String].self, from: d)["device_id"] ?? ""
            deviceID = id
            return id
        } catch APIError.http(409, _) {
            // Already registered (e.g. reinstall kept the enclave key): server derives the id from the key.
            // Mirrors auth.device_id_for: "dev_" + first 24 hex chars of SHA-256(X9.63 key).
            let id = SHA256.hash(data: identity.publicKeyX963).prefix(12).map { String(format: "%02x", $0) }.joined()
            deviceID = "dev_" + id
            return deviceID!
        }
    }

    func serverTime() async throws -> Double {
        let (d, _) = try await request("GET", "/v1/time", anonymous: true)
        struct T: Decodable { let server_time: Double }
        return try envelope(d).verified(T.self, keys: serverKeys).server_time
    }

    /// Returns the verified session payload together with its envelope (kept as the lock anchor).
    func currentSession() async throws -> (SessionEnvelopePayload, SignedEnvelope) {
        let (d, _) = try await request("GET", "/v1/sessions/current")
        let env = try envelope(d)
        return (try env.verified(SessionEnvelopePayload.self, keys: serverKeys), env)
    }

    func createSession(endsAt: Date, layers: [String], commitment: LockSession.Commitment, policyVersion: String,
                       configHash: String, timezone: String, consentVersion: String) async throws -> (SessionEnvelopePayload, SignedEnvelope) {
        var c: [String: Any] = ["kind": commitment.kind]
        if let h = commitment.cooldownHours { c["cooldown_hours"] = h }
        let body = try json([
            "ends_at": endsAt.timeIntervalSince1970, "layers": layers, "commitment": c,
            "consent": ["text_version": consentVersion, "accepted": true],
            "policy_version": policyVersion, "config_hash": configHash, "timezone": timezone,
        ])
        let (d, _) = try await request("POST", "/v1/sessions", body: body)
        let env = try envelope(d)
        return (try env.verified(SessionEnvelopePayload.self, keys: serverKeys), env)
    }

    /// `body` is JSON already serialised by the caller: a [String: Any] is not Sendable.
    func mutate(_ sid: String, _ action: String, jsonBody body: Data) async throws -> (SessionEnvelopePayload, SignedEnvelope) {
        let (d, _) = try await request("POST", "/v1/sessions/\(sid)/\(action)", body: body)
        let env = try envelope(d)
        return (try env.verified(SessionEnvelopePayload.self, keys: serverKeys), env)
    }

    func healthReport(_ layers: [String: String]) async throws -> SignedEnvelope {
        let (d, _) = try await request("POST", "/v1/health-report", body: try json(["layers": layers]))
        struct R: Decodable { struct E: Decodable { let payload_json: String; let sig_b64: String; let alg: String }; let receipt: E }
        let r = try JSONDecoder().decode(R.self, from: d).receipt
        let env = SignedEnvelope(payloadJSON: r.payload_json, sigB64: r.sig_b64, alg: r.alg)
        _ = try env.verified(ReceiptProbe.self, keys: serverKeys)   // reject unverifiable receipts early
        return env
    }

    func dnsConfig() async throws -> (dohURL: URL, serverName: String) {
        let (d, _) = try await request("GET", "/v1/dns/config")
        struct C: Decodable { let doh_url: String; let server_name: String }
        let c = try JSONDecoder().decode(C.self, from: d)
        guard let u = URL(string: c.doh_url), u.scheme == "https" else { throw APIError.badResponse }
        return (u, c.server_name)
    }

    func pairingCode() async throws -> (code: String, expiresAt: Date) {
        let (d, _) = try await request("POST", "/v1/guardian/pairing-codes", body: Data("{}".utf8))
        struct P: Decodable { let code: String; let expires_at: Double }
        let p = try JSONDecoder().decode(P.self, from: d)
        return (p.code, Date(timeIntervalSince1970: p.expires_at))
    }

    func exportMyData() async throws -> Data { try await request("GET", "/v1/me/export").0 }
    func deleteMe() async throws { _ = try await request("DELETE", "/v1/me") }

    func policyManifest() async throws -> Data { try await request("GET", "/v1/policy/manifest").0 }
    func artifact(_ name: String, etag: String?) async throws -> (Data?, String?) {
        let (d, r) = try await request("GET", "/v1/policy/artifacts/\(name)", extraHeaders: etag.map { ["If-None-Match": $0] } ?? [:])
        return r.statusCode == 304 ? (nil, etag) : (d, r.value(forHTTPHeaderField: "ETag"))
    }
}

private struct ReceiptProbe: Decodable { let kind: String; let utc_day: Int }
