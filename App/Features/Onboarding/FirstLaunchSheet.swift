import SwiftUI

/// One-time wizard asking what the user tags. Choosing a mode stores it, which dismisses the sheet.
struct FirstLaunchSheet: View {
    @Bindable var model: LibraryModel
    @State private var showGuide = true

    var body: some View {
        VStack(spacing: 16) {
            Text("What do you tag?")
                .font(.title2.bold())
            HStack(spacing: 12) {
                ForEach(TaggingMode.allCases, id: \.self) { mode in
                    Button(mode.displayName) { choose(mode) }
                        .controlSize(.large)
                        .keyboardShortcut(mode == .audiobooks ? .defaultAction : .none)
                }
            }
            Toggle("Show step guide after opening a folder", isOn: $showGuide)
            Text("You can change this in Settings (\u{2318},).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 400)
        .interactiveDismissDisabled()
    }

    private func choose(_ mode: TaggingMode) {
        model.showsGuide = showGuide
        model.taggingMode = mode
    }
}
