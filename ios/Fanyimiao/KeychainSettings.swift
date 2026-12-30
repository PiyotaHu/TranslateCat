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
              var cfg = try? JSONDecoder().decode(TranslatorConfig.self, from: data)
        else {
            var initial = TranslatorConfig()
            let (defKey, defBase) = bundledDefaults()
            if !defKey.isEmpty { initial.apiKey = defKey }
            if !defBase.isEmpty { initial.customBaseUrl = defBase }
            return initial
        }
        let (defKey, defBase) = bundledDefaults()
        if cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !defKey.isEmpty {
            cfg.apiKey = defKey
        }
        if cfg.customBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !defBase.isEmpty {
            cfg.customBaseUrl = defBase
        }
        return cfg
    }

    private func bundledDefaults() -> (apiKey: String, baseUrl: String) {
        let info = Bundle.main.infoDictionary
        func clean(_ key: String) -> String {
            let v = (info?[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.hasPrefix("$(") ? "" : v
        }
        return (clean("DEFAULT_DASHSCOPE_API_KEY"), clean("DEFAULT_DASHSCOPE_BASE_URL"))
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
