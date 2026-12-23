import Foundation
import Security

/// The Claude key. In the Keychain, on this iPad only. It is never shown again,
/// and is only read to be put into a request to Anthropic.
enum KeyStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "bail-out.claude.key",
        kSecAttrAccount as String: "local", kSecAttrSynchronizable as String: false]

    static var present: Bool { read() != nil }

    /// False when it doesn't look like a Claude key, or couldn't be saved.
    static func save(_ text: String) -> Bool {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-"), key.count > 30, key.count < 400, key.unicodeScalars.allSatisfy({ (33...126).contains($0.value) }) else { return false }
        // Also when another app is in front, but only after the iPad was unlocked once.
        let data: [String: Any] = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query.merging(data) { _, n in n } as CFDictionary, nil) == errSecSuccess
    }
    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
