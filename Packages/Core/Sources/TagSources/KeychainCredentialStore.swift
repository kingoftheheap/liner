import Foundation
import Security

/// Stores secrets in the macOS login Keychain as generic-password items keyed by a
/// constant service + the account name. No access group, so it works in an unsigned /
/// ad-hoc app without entitlements. (SRC-06.)
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    public init(service: String = "com.liner.credentials") {
        self.service = service
    }

    /// The item's identity: class, service and account. Each call adds its own keys.
    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func token(for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let token = String(data: data, encoding: .utf8)
        else { return nil }
        return token
    }

    /// Attributes-only query (no `kSecReturnData`), so it does not read the secret.
    /// Any status other than `errSecSuccess` (including `errSecItemNotFound`) is `false`.
    public func hasToken(for account: String) -> Bool {
        var query = baseQuery(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    public func setToken(_ token: String, for account: String) throws {
        let base = baseQuery(account)
        let data = Data(token.utf8)
        let updateStatus = SecItemUpdate(base as CFDictionary,
                                         [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw CredentialError.keychain(addStatus) }
        } else if updateStatus != errSecSuccess {
            throw CredentialError.keychain(updateStatus)
        }
    }

    public func deleteToken(for account: String) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialError.keychain(status)
        }
    }
}
