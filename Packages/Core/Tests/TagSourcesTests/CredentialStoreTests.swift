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
