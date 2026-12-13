import Foundation

public protocol CredentialStore: Sendable {
    /// Reads the secret. Call only when a request is about to use it: on the Keychain this
    /// can show a password prompt.
    func token(for account: String) -> String?
    /// Whether a secret is stored, without reading it. Use this to render UI and to decide
    /// which sources are offered.
    func hasToken(for account: String) -> Bool
    func setToken(_ token: String, for account: String) throws
    func deleteToken(for account: String) throws
}

public enum CredentialError: Error, Equatable {
    case keychain(OSStatus)
}

/// Non-persistent store — the injectable test double (and a fallback that simply
/// doesn't remember tokens across launches). Thread-safe.
public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    public init() {}
    public func token(for account: String) -> String? {
        lock.withLock { tokens[account] }
    }

    public func hasToken(for account: String) -> Bool {
        lock.withLock { tokens[account] != nil }
    }

    public func setToken(_ token: String, for account: String) throws {
        lock.withLock { tokens[account] = token }
    }

    public func deleteToken(for account: String) throws {
        lock.withLock { tokens[account] = nil }
    }
}
