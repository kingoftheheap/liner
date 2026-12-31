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

/// Reads each secret from the wrapped store once, then keeps it in memory for the rest of the
/// launch (#103). On the Keychain every read of an ad-hoc signed build can show a password
/// prompt, and one Get Tags can send many requests; this leaves one read per launch. (For
/// a build macOS doesn't know yet, that read shows two boxes when "Allow" is clicked: one
/// for the item's access list, one for its partition list.)
///
/// A read that finds nothing (Deny, or no item) isn't kept, so the next request asks again.
/// Reads go one at a time, so requests made together share one prompt; `hasToken` doesn't
/// wait for them, because the main thread calls it. A token set or deleted while a read
/// waits wins over what that read returns.
public final class CachingCredentialStore: CredentialStore, @unchecked Sendable {
    private let inner: CredentialStore
    /// Guards `cache` and `changes`; held only briefly, never across a read of `inner`.
    private let lock = NSLock()
    /// Lets one read of `inner` run at a time.
    private let readLock = NSLock()
    private var cache: [String: String] = [:]
    /// Counts sets and deletes per account, so a read that started before one is dropped.
    private var changes: [String: Int] = [:]

    public init(wrapping inner: CredentialStore) {
        self.inner = inner
    }

    public func token(for account: String) -> String? {
        if let cached = lock.withLock({ cache[account] }) { return cached }
        return readLock.withLock {
            let (cached, changesBefore) = lock.withLock { (cache[account], changes[account]) }
            if let cached { return cached }
            let read = inner.token(for: account)
            return lock.withLock {
                guard changes[account] == changesBefore else { return cache[account] }
                if let read { cache[account] = read }
                return read
            }
        }
    }

    public func hasToken(for account: String) -> Bool {
        if lock.withLock({ cache[account] != nil }) { return true }
        return inner.hasToken(for: account)
    }

    public func setToken(_ token: String, for account: String) throws {
        try inner.setToken(token, for: account)
        lock.withLock {
            cache[account] = token
            changes[account, default: 0] += 1
        }
    }

    public func deleteToken(for account: String) throws {
        try inner.deleteToken(for: account)
        lock.withLock {
            cache[account] = nil
            changes[account, default: 0] += 1
        }
    }
}
