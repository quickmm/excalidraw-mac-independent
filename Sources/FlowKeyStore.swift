import Foundation
#if !TESTING
import Security
#endif

enum FlowKeyStore {
    private enum Failure: LocalizedError {
        case provider, invalidKey, access, unavailable

        var errorDescription: String? {
            switch self {
            case .provider: return "不支持此 AI 服务。"
            case .invalidKey: return "请输入有效的 API 密钥，密钥中不能有空格或换行。"
            case .access: return "未获准访问密钥。请解锁登录钥匙串并允许 Excalidraw 访问后重试。"
            case .unavailable: return "无法完成钥匙串操作，请稍后重试。"
            }
        }
    }

    private static func validate(_ account: String) throws {
        guard account == "openAI" || account == "deepSeek" else { throw Failure.provider }
    }

    #if TESTING
    private static let lock = NSLock()
    private static var values = [String: String]()
    #else
    // Use the local macOS login keychain and its default application ACL.
    // Ad hoc builds have no team-scoped Keychain access group.
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.sketchdesk.mac.flow.provider-api-key",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    private static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed:
            throw Failure.access
        default: throw Failure.unavailable
        }
    }
    #endif

    static func read(_ account: String) throws -> String? {
        try validate(account)
        #if TESTING
        lock.lock()
        defer { lock.unlock() }
        return values[account]
        #else
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { throw Failure.unavailable }
        return key
        #endif
    }

    static func save(_ key: String, for account: String) throws {
        try validate(account)
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure.invalidKey
        }
        #if TESTING
        lock.lock()
        defer { lock.unlock() }
        values[account] = value
        #else
        // An upgrade may require fresh approval. Never replace a denied item
        // by deleting and re-adding it, even if a subsequent add reports a duplicate.
        let data = Data(value.utf8)
        var request = query(account)
        if try read(account) != nil {
            let changes = [kSecValueData as String: data]
            try check(SecItemUpdate(request as CFDictionary, changes as CFDictionary))
        } else {
            request[kSecValueData as String] = data
            request[kSecAttrLabel as String] = account == "openAI" ? "Excalidraw – OpenAI" : "Excalidraw – DeepSeek"
            try check(SecItemAdd(request as CFDictionary, nil))
        }
        #endif
    }

    static func remove(_ account: String) throws {
        try validate(account)
        #if TESTING
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: account)
        #else
        guard try read(account) != nil else { return }
        let status = SecItemDelete(query(account) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
        #endif
    }
}
