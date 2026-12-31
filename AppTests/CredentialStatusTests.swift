import Foundation
import Testing
@testable import Liner
@testable import TagSources

/// #48: deciding which sources are offered, and rendering "Token set", must never read a
/// secret. On the Keychain a read (`token(for:)`) can show a password prompt, and Liner's
/// ad-hoc signature makes macOS forget "Always Allow" on every rebuild.
/// This spy counts secret reads so the tests can assert there are none.
private final class SpyCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private var reads = 0

    var tokenReadCount: Int {
        lock.withLock { reads }
    }

    func token(for account: String) -> String? {
        lock.withLock {
            reads += 1
            return tokens[account]
        }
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

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("liner-cred-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func definitionRequiringSecret(id: String) throws -> SourceDefinition {
    let search = try RequestSpec(
        urlTemplate: "https://api.example.com/search?q={query}",
        headers: [:],
        resultsPath: ValuePath("results[]"),
        fields: [
            "id": FieldMapping(path: ValuePath("id"), transforms: []),
            "title": FieldMapping(path: ValuePath("title"), transforms: []),
        ]
    )
    let release = try RequestSpec(
        urlTemplate: "https://api.example.com/release/{id}",
        headers: [:],
        resultsPath: ValuePath("tracks[]"),
        fields: [
            "title": FieldMapping(path: ValuePath("album"), transforms: []),
            "track.title": FieldMapping(path: ValuePath("title"), transforms: []),
        ]
    )
    let auth = AuthSpec(
        placement: .header, name: "Authorization", format: "Bearer {secret}", required: true
    )
    return SourceDefinition(
        id: id, displayName: "Secret Source", search: search, release: release,
        cover: nil, auth: auth, minRequestInterval: 0.2
    )
}

@MainActor
@Test func discogsAvailabilityAndStatusNeverReadTheSecret() throws {
    let spy = SpyCredentialStore()
    let model = LibraryModel()
    model.credentialStore = spy

    #expect(!model.discogsTokenIsSet)
    #expect(!model.availableSources.map(\.id).contains("discogs"))

    // A token stored behind the model's back (e.g. a previous launch) is picked up by refresh.
    try spy.setToken("TESTTOKEN", for: "discogs")
    model.refreshCredentialStatus()
    #expect(model.discogsTokenIsSet)
    #expect(model.availableSources.map(\.id).contains("discogs"))

    try model.clearDiscogsToken()
    #expect(!model.discogsTokenIsSet)
    #expect(!model.availableSources.map(\.id).contains("discogs"))

    try model.setDiscogsToken("NEWTOKEN")
    #expect(model.discogsTokenIsSet)
    #expect(model.availableSources.map(\.id).contains("discogs"))

    #expect(spy.tokenReadCount == 0)
}

@MainActor
@Test func customSourceSecretCheckNeverReadsTheSecret() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let spy = SpyCredentialStore()
    let model = LibraryModel()
    model.credentialStore = spy
    model.definitionStore = SourceDefinitionStore(directory: dir)
    try model.saveDefinition(definitionRequiringSecret(id: "custom-secret"))

    #expect(!model.hasCustomToken(for: "custom-secret"))
    #expect(!model.availableSources.map(\.id).contains("custom-secret"))

    try model.setCustomToken("shh", for: "custom-secret")
    #expect(model.hasCustomToken(for: "custom-secret"))
    #expect(model.availableSources.map(\.id).contains("custom-secret"))

    #expect(spy.tokenReadCount == 0)
}

/// The cached flag starts false (no Keychain query at init) and the launch path
/// (`loadCustomDefinitions()`) refreshes it from the injected store, without reading the secret.
@MainActor
@Test func launchRefreshUsesTheInjectedStore() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = LibraryModel()
    #expect(!model.discogsTokenIsSet)

    let spy = SpyCredentialStore()
    model.definitionStore = SourceDefinitionStore(directory: dir)
    model.credentialStore = spy
    #expect(!model.discogsTokenIsSet)

    // Stored behind the model's back (as by a previous launch); only the launch path sees it.
    try spy.setToken("TESTTOKEN", for: "discogs")
    #expect(!model.discogsTokenIsSet)
    model.loadCustomDefinitions()
    #expect(model.discogsTokenIsSet)
    #expect(spy.tokenReadCount == 0)
}

/// #103: the app reads each Keychain secret once per launch, through the caching store.
@MainActor
@Test func theModelsKeychainStoreIsReadOncePerLaunch() {
    #expect(LibraryModel().credentialStore is CachingCredentialStore)
}
