import Foundation
import Security

/// Stores API credentials strictly in the iOS Keychain (never hardcoded in source code).
final class KeychainSettings {
    private let service = "com.muxiva.fanyimiao.config"
    private let configKey = "translator_config_v1"

    func load() -> TranslatorConfig {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: configKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let cfg = try? JSONDecoder().decode(TranslatorConfig.self, from: data)
        else {
            return TranslatorConfig()
        }
        return cfg
    }

    func save(_ config: TranslatorConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: configKey,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }
}
