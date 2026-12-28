import Foundation
import Providers
import Security

/// The pasted keys, one for each service, in the login Keychain, so they outlive a restart. Readable only while the Mac is unlocked and
/// never synced to other devices. Only Forget in Settings removes one. Never logged.
enum KeyStore {
    private static let service = "io.github.withalignai.openvoicecursor"

    /// A key belongs to the address it was given for, so it never goes to another one after an edit of the settings file.
    static func account(_ service: ModelService) -> String {
        service == .openAI ? "OpenAI API key" : "\(service.id) API key for \(service.baseURL.absoluteString)"
    }

    private static func query(_ service: ModelService) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: account(service)]
    }

    /// Whether there is one, without reading it, so macOS never has to ask the user.
    static func has(_ service: ModelService) -> Bool {
        var search = query(service)
        search[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(search as CFDictionary, nil) == errSecSuccess
    }

    static func load(_ service: ModelService) -> String? {
        var item: CFTypeRef?
        var search = query(service)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Replaces any saved key. False when the Keychain refused it.
    @discardableResult
    static func save(_ key: String, for service: ModelService) -> Bool {
        let data = Data(key.utf8)
        let update = SecItemUpdate(query(service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var item = query(service)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrLabel as String] = "Open Voice Cursor \(service.name) API key"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ service: ModelService) {
        SecItemDelete(query(service) as CFDictionary)
    }
}
