import CryptoKit
import Foundation
import Security

/// 128-bit recovery secret shown as 27 Crockford base32 characters (26 data + 1 check),
/// grouped XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-XX. Typo-tolerant (O->0, I/L->1, case-insensitive).
/// Mirrors `recovery_code_from_bytes` / `parse_recovery_code` in igref.py.
public struct RecoveryCode: Sendable, Equatable {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    public let secret: Data   // 16 bytes

    public enum Failure: Error, Equatable { case malformed, checksum, outOfRange }

    public static func generate() -> RecoveryCode {
        var bytes = [UInt8](repeating: 0, count: 16)
        precondition(SecRandomCopyBytes(kSecRandomDefault, 16, &bytes) == errSecSuccess)
        return RecoveryCode(secret: Data(bytes))
    }

    public init(secret: Data) {
        precondition(secret.count == 16)
        self.secret = secret
    }

    public init(parsing text: String) throws {
        var s = text.uppercased().filter { $0 != "-" && $0 != " " }
        s = String(s.map { $0 == "O" ? "0" : ($0 == "I" || $0 == "L") ? "1" : $0 })
        let idx = s.compactMap { Self.alphabet.firstIndex(of: $0) }
        guard s.count == 27, idx.count == 27 else { throw Failure.malformed }
        let body = Array(idx[0..<26])
        guard Self.checksum(body) == idx[26] else { throw Failure.checksum }
        // 26 * 5 = 130 bits; the top 2 must be zero for a 128-bit value.
        guard body[0] < 8 else { throw Failure.outOfRange }
        var bits = [UInt8](repeating: 0, count: 17) // big-endian accumulator with headroom
        for v in body { Self.shiftLeft5(&bits, add: UInt8(v)) }
        guard bits[0] == 0 else { throw Failure.outOfRange }
        self.secret = Data(bits[1...])
    }

    public var formatted: String {
        var bytes = [UInt8](secret)
        var vals = [Int](repeating: 0, count: 26)
        for i in (0..<26).reversed() { vals[i] = Self.divmod32(&bytes) }
        let s = vals.map { String(Self.alphabet[$0]) }.joined() + String(Self.alphabet[Self.checksum(vals)])
        let a = Array(s)
        return stride(from: 0, to: 25, by: 5).map { String(a[$0..<$0 + 5]) }.joined(separator: "-") + "-" + String(a[25...])
    }

    static func checksum(_ v: [Int]) -> Int { v.enumerated().reduce(0) { $0 + $1.element * ($1.offset + 1) } % 32 }

    static func shiftLeft5(_ b: inout [UInt8], add: UInt8) {
        var carry = Int(add)
        for i in (0..<b.count).reversed() {
            let v = Int(b[i]) << 5 | carry
            b[i] = UInt8(v & 0xFF)
            carry = v >> 8
        }
    }

    /// Divide a big-endian number by 32 in place, return the remainder.
    static func divmod32(_ b: inout [UInt8]) -> Int {
        var rem = 0
        for i in 0..<b.count {
            let cur = rem << 8 | Int(b[i])
            b[i] = UInt8(cur / 32)
            rem = cur % 32
        }
        return rem
    }
}

/// File format "IGBK" v1:  magic(4) | version(1) | salt(16) | nonce(12) | AES-256-GCM(ciphertext || tag)
/// key = HKDF-SHA256(secret, salt, info "ironguard-backup-v1"), AAD = the 33-byte header,
/// plaintext = raw-DEFLATE(JSON). Identical to igref.encrypt_backup / decrypt_backup.
public enum BackupCrypto {
    static let magic = Data("IGBK".utf8)
    static let version: UInt8 = 1
    static let info = Data("ironguard-backup-v1".utf8)

    public enum Failure: Error, Equatable { case notABackup, unsupportedVersion, wrongCodeOrCorrupted, decompression }

    static func key(_ secret: Data, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: info, outputByteCount: 32)
    }

    public static func seal(json: Data, code: RecoveryCode, salt: Data? = nil, nonce: Data? = nil) throws -> Data {
        let salt = salt ?? Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let nonceData = nonce ?? Data(AES.GCM.Nonce())
        var header = magic
        header.append(version); header.append(salt); header.append(nonceData)
        let compressed = try (json as NSData).compressed(using: .zlib) as Data // raw DEFLATE
        let box = try AES.GCM.seal(compressed, using: key(code.secret, salt: salt),
                                   nonce: try AES.GCM.Nonce(data: nonceData), authenticating: header)
        return header + box.ciphertext + box.tag
    }

    public static func open(_ blob: Data, code: RecoveryCode) throws -> Data {
        guard blob.count >= 33 + 16, blob.prefix(4) == magic else { throw Failure.notABackup }
        guard blob[blob.startIndex + 4] == version else { throw Failure.unsupportedVersion }
        let b = Data(blob) // re-base indices
        let header = b[0..<33], salt = b[5..<21], nonce = b[21..<33]
        let body = b[33...]
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: body.dropLast(16), tag: body.suffix(16))
            let compressed = try AES.GCM.open(box, using: key(code.secret, salt: Data(salt)), authenticating: header)
            do { return try (compressed as NSData).decompressed(using: .zlib) as Data } catch { throw Failure.decompression }
        } catch let f as Failure { throw f } catch { throw Failure.wrongCodeOrCorrupted }
    }
}
