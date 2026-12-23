import Foundation
import Security

/// The pairing lets its holder control this iPad. It stays in the Keychain, on
/// this device only, and is never written to the report.
enum PairStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "bail-out.tap-test.pairing",
        kSecAttrAccount as String: "local", kSecAttrSynchronizable as String: false]

    static var present: Bool { (try? read()) != nil }

    static func save(_ bytes: Data) throws {
        let data: [String: Any] = [kSecValueData as String: bytes,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var code = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if code == errSecItemNotFound { code = SecItemAdd(query.merging(data) { _, n in n } as CFDictionary, nil) }
        guard code == errSecSuccess else { throw FlightFault.pairSaved }
    }
    static func read() throws -> Data {
        var q = query
        q[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess,
              let bytes = found as? Data, !bytes.isEmpty else { throw FlightFault.pairSaved }
        return bytes
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
