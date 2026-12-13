import AppKit
import SwiftUI
import TagKit
import TagSources

/// App Settings scene: lets the user store/clear the Discogs API token used by
/// the online tag sources (SRC-06). Backed by `LibraryModel.credentialStore`.
struct SettingsView: View {
    @Bindable var model: LibraryModel
    @State private var tokenInput: String = ""
    @State private var message: String = ""
    @State private var messageClear: Task<Void, Never>?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section("Tagging") {
                Picker("What I tag most", selection: Binding(
                    get: { model.taggingMode },
                    set: { model.taggingMode = $0 }
                )) {
                    if model.taggingMode == nil {
                        Text("Not chosen").tag(TaggingMode?.none)
                    }
                    ForEach(TaggingMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(TaggingMode?.some(mode))
                    }
                }
                Toggle("Show step guide after opening a folder", isOn: $model.showsGuide)
                Toggle(
                    "Include subfolders when opening or dropping a folder",
                    isOn: $model.includesSubfolders
                )
            }

            Section {
                Picker("ID3v2 version when saving", selection: $model.id3SaveOptions.version) {
                    ForEach(ID3SaveOptions.Version.allCases, id: \.self) { version in
                        Text(version.label).tag(version)
                    }
                }
                Toggle("Remove ID3v1 tags from MP3 files", isOn: $model.id3SaveOptions.removeID3v1)
            } header: {
                Text("MP3, WAV and AIFF Tags")
            } footer: {
                Text("""
                Some older players and car stereos read only ID3v2.3. ID3v1 is an old tag at the \
                end of MP3 files that holds 30 characters per field; Liner updates it when a file \
                has one and doesn't add it.
                """)
                .foregroundStyle(.secondary)
            }

            BackupSettingsSection(model: model)

            Section("Online Sources") {
                // Never prefilled: showing the stored token would read the secret, which can
                // ask for the Keychain password every time Settings opens (#48).
                SecureField(
                    "Discogs token",
                    text: $tokenInput,
                    prompt: Text(model.discogsTokenIsSet
                        ? "Saved. Paste a new token to replace it."
                        : "Paste a Discogs token")
                )
                .textFieldStyle(.roundedBorder)
                Text("Create a personal access token at discogs.com → Settings → Developers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link(
                    "Get a token",
                    destination: URL(string: "https://www.discogs.com/settings/developers")!
                )
                HStack {
                    Button("Save Token") {
                        do {
                            try model
                                .setDiscogsToken(tokenInput
                                    .trimmingCharacters(in: .whitespacesAndNewlines))
                            tokenInput = ""
                            flash(String(localized: "Saved."))
                        } catch {
                            showError(String(localized: "Couldn't save the token."))
                        }
                    }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Remove Token") {
                        do {
                            try model.clearDiscogsToken()
                            tokenInput = ""
                            flash(String(localized: "Removed."))
                        } catch {
                            showError(
                                String(
                                    localized: "Couldn't remove the token from the Keychain. Try again."
                                )
                            )
                        }
                    }
                    .disabled(!model.discogsTokenIsSet)
                }
                Text(message.isEmpty
                    ? (model.discogsTokenIsSet
                        ? String(localized: "Token set") : String(localized: "No token set"))
                    : message)
                    .font(.caption)
                    .foregroundStyle(message.isEmpty ? .primary : .secondary)
            }

            Section("Custom Sources") {
                Text(CountText.customSourceSummary(
                    custom: model.customDefinitions.count,
                    builtIn: StarterDefinitions.all.count
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                Button("Manage Custom Sources…") { openWindow(id: "customSources") }
            }
        }
        .formStyle(.grouped)
        // The grouped form is flexible, so the window could be dragged shorter than the
        // form and cut off "Custom Sources". Fixing the height to the form's fitting
        // height keeps every section visible.
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 460, idealWidth: 460)
        .onAppear {
            model.refreshCredentialStatus()
            model.loadCustomDefinitions()
        }
        // The Settings window can stay open while the token changes elsewhere (for example in
        // Keychain Access), so re-check whenever a window becomes key. Attributes only: this
        // never reads the secret (#48).
        .onReceive(NotificationCenter.default
            .publisher(for: NSWindow.didBecomeKeyNotification))
        { _ in
            model.refreshCredentialStatus()
        }
    }

    /// Transient confirmation: replaces the steady status line for 4 s.
    private func flash(_ text: String) {
        messageClear?.cancel()
        message = text
        messageClear = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            message = ""
        }
    }

    /// Errors stay until the next action.
    private func showError(_ text: String) {
        messageClear?.cancel()
        message = text
    }
}

extension ID3SaveOptions.Version {
    /// The Settings label; the raw value is what's stored.
    var label: String {
        switch self {
        case .keep: String(localized: "Keep each file's version")
        case .v23: String(localized: "ID3v2.3")
        case .v24: String(localized: "ID3v2.4")
        }
    }
}
