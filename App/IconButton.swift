import SwiftUI

/// A borderless icon-only button with a 24 pt hit area. The title is the accessibility
/// label and, unless `help` is given, the tooltip.
struct IconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var help: LocalizedStringKey?
    let action: () -> Void

    init(
        _ title: LocalizedStringKey,
        systemImage: String,
        help: LocalizedStringKey? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help ?? title)
    }
}
