import Foundation
import Security
import Testing
@testable import TagSources

@Test func inMemoryStoreRoundTrips() throws {
    let store = InMemoryCredentialStore()
    #expect(store.token(for: "discogs") == nil)
    try store.setToken("abc123", for: "discogs")
    #expect(store.token(for: "discogs") == "abc123")
    try store.setToken("xyz", for: "discogs") // overwrite
    #expect(store.token(for: "discogs") == "xyz")
    try store.deleteToken(for: "discogs")
    #expect(store.token(for: "discogs") == nil)
}

@Test func inMemoryStoreReportsPresenceWithoutTheSecret() throws {
    let store = InMemoryCredentialStore()
    #expect(!store.hasToken(for: "discogs"))
    try store.setToken("abc123", for: "discogs")
    #expect(store.hasToken(for: "discogs"))
    #expect(!store.hasToken(for: "other"))
    try store.deleteToken(for: "discogs")
    #expect(!store.hasToken(for: "discogs"))
}

@Test func keychainStoreRoundTrips() throws {
    // Real Keychain, unique account so it never collides; cleaned up at the end.
    // If the environment has no usable keychain (locked CI), setToken throws — treat as skip.
    let store = KeychainCredentialStore(service: "com.liner.credentials.test")
    let account = "test-\(UUID().uuidString)"
    do { try store.setToken("secret-\(account)", for: account) }
    catch let CredentialError.keychain(status)
        where status == errSecInteractionNotAllowed || status == errSecNotAvailable || status ==
        errSecMissingEntitlement
    {
        return // no usable keychain in this environment; InMemory test covers the contract
    }
    defer { try? store.deleteToken(for: account) }
    #expect(store.hasToken(for: account))
    #expect(store.token(for: account) == "secret-\(account)")
    try store
        .setToken("secret2-\(account)", for: account) // overwrite: exercises SecItemUpdate branch
    #expect(store.token(for: account) == "secret2-\(account)")
    try store.deleteToken(for: account)
    #expect(store.token(for: account) == nil)
    #expect(!store.hasToken(for: account))
}

/// Counts secret reads, and can hold a read until the test lets it go (#103).
private final class CountingCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private var reads = 0
    /// When set, `token(for:)` signals `readStarted` and waits on this before reading.
    var gate: DispatchSemaphore?
    let readStarted = DispatchSemaphore(value: 0)

    var readCount: Int {
        lock.withLock { reads }
    }

    func token(for account: String) -> String? {
        lock.withLock { reads += 1 }
        if let gate {
            readStarted.signal()
            gate.wait()
        }
        return lock.withLock { tokens[account] }
    }

    func hasToken(for account: String) -> Bool {
        lock.withLock { tokens[account] != nil }
    }

    func setToken(_ token: String, for account: String) throws {
        lock.withLock { tokens[account] = token }
    }

    func deleteToken(for account: String) throws {
        lock.withLock { tokens[account] = nil }
    }
}

/// #103: each Keychain read can show a password prompt, so a token is read once per launch.
@Test func cachingStoreReadsEachSecretOnce() throws {
    let inner = CountingCredentialStore()
    try inner.setToken("abc", for: "discogs")
    try inner.setToken("shh", for: "custom.x")
    let store = CachingCredentialStore(wrapping: inner)

    #expect(store.token(for: "discogs") == "abc")
    #expect(store.token(for: "discogs") == "abc")
    #expect(store.token(for: "custom.x") == "shh")
    #expect(store.token(for: "custom.x") == "shh")
    #expect(inner.readCount == 2)
}

/// A read that finds nothing (a click on Deny, or no item) is tried again next time.
@Test func cachingStoreRetriesAFailedRead() throws {
    let inner = CountingCredentialStore()
    let store = CachingCredentialStore(wrapping: inner)

    #expect(store.token(for: "discogs") == nil)
    try inner.setToken("abc", for: "discogs")
    #expect(store.token(for: "discogs") == "abc")
    #expect(inner.readCount == 2)
}

/// Setting a token stores it and keeps it, so it isn't read back; deleting forgets it.
@Test func cachingStoreFollowsSetAndDelete() throws {
    let inner = CountingCredentialStore()
    let store = CachingCredentialStore(wrapping: inner)

    try store.setToken("new", for: "discogs")
    #expect(inner.hasToken(for: "discogs"))
    #expect(store.hasToken(for: "discogs"))
    #expect(store.token(for: "discogs") == "new")
    #expect(inner.readCount == 0)

    try store.deleteToken(for: "discogs")
    #expect(!inner.hasToken(for: "discogs"))
    #expect(!store.hasToken(for: "discogs"))
    #expect(store.token(for: "discogs") == nil)
}

/// Searches run at the same time read the token once, not once each.
@Test func cachingStoreReadsOnceWhenAskedTwiceAtOnce() async throws {
    let inner = CountingCredentialStore()
    try inner.setToken("abc", for: "discogs")
    let store = CachingCredentialStore(wrapping: inner)

    let results = await withTaskGroup(of: String?.self) { group in
        for _ in 0 ..< 8 {
            group.addTask { store.token(for: "discogs") }
        }
        return await group.reduce(into: [String?]()) { $0.append($1) }
    }
    #expect(results == Array(repeating: "abc", count: 8))
    #expect(inner.readCount == 1)
}

/// Reads a token on another thread; the returned closure waits for the result.
private func readInBackground(_ store: CredentialStore, _ account: String) -> () -> String? {
    final class Box: @unchecked Sendable {
        var value: String?
    }
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        box.value = store.token(for: account)
        done.signal()
    }
    return {
        done.wait()
        return box.value
    }
}

/// A token set while an older read is still waiting on its prompt is the one kept.
@Test func cachingStoreKeepsATokenSetDuringARead() throws {
    let inner = CountingCredentialStore()
    try inner.setToken("old", for: "discogs")
    let gate = DispatchSemaphore(value: 0)
    inner.gate = gate
    let store = CachingCredentialStore(wrapping: inner)

    let read = readInBackground(store, "discogs")
    inner.readStarted.wait()
    inner.gate = nil
    try store.setToken("new", for: "discogs")
    gate.signal()
    _ = read()

    #expect(store.token(for: "discogs") == "new")
}

/// Checking whether a token is stored, while a read waits on its prompt, doesn't wait for it
/// (the Settings window and the source list call it on the main thread).
@Test func cachingStorePresenceCheckDoesNotWaitForARead() throws {
    let inner = CountingCredentialStore()
    try inner.setToken("abc", for: "discogs")
    let gate = DispatchSemaphore(value: 0)
    inner.gate = gate
    let store = CachingCredentialStore(wrapping: inner)

    let read = readInBackground(store, "discogs")
    inner.readStarted.wait()
    #expect(store.hasToken(for: "discogs"))
    gate.signal()
    #expect(read() == "abc")
}
