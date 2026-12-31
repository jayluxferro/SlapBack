import Foundation
import Security

/// Stores app configuration in the macOS Keychain for secure backup and restore.
final class KeychainStore {
    private static let service = "com.slapback.app"

    private static let doubleKeys: Set<String> = [
        "sensitivity", "volume", "cooldown", "idleMinutes"
    ]
    private static let boolKeys: Set<String> = [
        "dynamicVolume", "screenFlash", "confetti", "screenShake", "hudEnabled",
        "showCountInMenuBar", "comboAnnouncer", "usbSounds", "hapticFeedback",
        "hapticPatterns", "idleTaunts", "gestureDetection", "audioDucking",
        "focusAwareness", "notifications", "autoCalibrate", "slapActions"
    ]
    private static let stringKeys: Set<String> = [
        "soundPack", "bundledPack", "bundledFile", "customPack", "slapActionScript"
    ]

    static func save(key: String, value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        // Atomic update-or-add so an existing backup is never lost if update fails.
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func delete(key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Config Backup/Restore

    static func backupSettings(defaults: UserDefaults = .standard) -> Bool {
        let allKeys = doubleKeys.union(boolKeys).union(stringKeys)
        var dict: [String: Any] = [:]
        for key in allKeys {
            if let val = defaults.object(forKey: key) {
                dict[key] = val
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return false }
        return save(key: "settings_backup", value: json)
    }

    static func restoreSettings(defaults: UserDefaults = .standard) -> Bool {
        guard let json = load(key: "settings_backup"),
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }

        for (key, value) in dict {
            if doubleKeys.contains(key), let num = value as? Double {
                defaults.set(num, forKey: key)
            } else if boolKeys.contains(key), let flag = value as? Bool {
                defaults.set(flag, forKey: key)
            } else if stringKeys.contains(key), let str = value as? String {
                defaults.set(str, forKey: key)
            }
        }
        return true
    }
}
