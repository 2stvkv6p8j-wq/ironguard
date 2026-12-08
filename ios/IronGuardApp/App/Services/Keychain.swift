import Foundation
import Security

/// Thin Keychain wrapper. Items survive app deletion on iOS today (undocumented behaviour,
/// so IronGuard also keeps an iCloud copy of what matters - see ContinuityService).
enum Keychain {
    enum Item: String {
        case deviceKey = "ig.device.key"            // SecureEnclave key blob, this device only
        case deviceID = "ig.device.id"
        case recoveryCode = "ig.backup.recovery"    // syncs via iCloud Keychain when the user opts in
        case lockAnchor = "ig.lock.anchor"          // server-signed session envelope (JSON)
        case installMarker = "ig.install.marker"    // detects reinstall vs first install
    }

    static func set(_ data: Data, _ item: Item, synchronizable: Bool = false) throws {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ironguard",
            kSecAttrAccount as String: item.rawValue,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecAttrSynchronizable as String] = synchronizable ? kCFBooleanTrue : kCFBooleanFalse
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = synchronizable ? kSecAttrAccessibleAfterFirstUnlock
                                                           : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func get(_ item: Item) -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ironguard",
            kSecAttrAccount as String: item.rawValue,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func delete(_ item: Item) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ironguard",
            kSecAttrAccount as String: item.rawValue,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        SecItemDelete(q as CFDictionary)
    }
}
