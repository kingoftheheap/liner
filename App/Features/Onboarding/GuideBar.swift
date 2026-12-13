import SwiftUI

/// One-row checklist shown after a folder opens: Get Tags, Save, Rename Files. Clicking a step
/// opens it (the same as its toolbar button); nothing runs without a click.
struct GuideBar: View {
    @Bindable var model: LibraryModel
    /// Opens the step's window or runs it, as its toolbar button does.
    var open: (GuideStep) -> Void

    private var allDone: Bool {
        model.completedGuideSteps.count == GuideStep.allCases.count
    }

    var body: some View {
        if let mode = model.taggingMode {
            HStack(spacing: 14) {
                if allDone {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    let firstPending = GuideStep.allCases
                        .first { !model.completedGuideSteps.contains($0) }
                    ForEach(GuideStep.allCases, id: \.self) { step in
                        let done = model.completedGuideSteps.contains(step)
                        Button { open(step) } label: {
                            Label(
                                step.label,
                                systemImage: done ? "checkmark.circle.fill" : "circle"
                            )
                            .foregroundStyle(step == firstPending ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(step == .save && (!model.canSave || model.isLoading))
                        .fixedSize(horizontal: step == .save, vertical: false)
                        .help(step == .save && !model
                            .canSave ? String(localized: "Nothing to save yet.") : mode
                            .guideHelp(step))
                        .accessibilityValue(done ? "done" : "not done")
                    }
                }
                Spacer()
                Button("Don't show again") { model.showsGuide = false }
                    .buttonStyle(.link)
                    .fixedSize()
                IconButton("Hide guide", systemImage: "xmark") { model.guideHiddenForFolder = true }
                    .fixedSize()
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .task(id: allDone) {
                guard allDone else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled {
                    model.guideHiddenForFolder = true
                }
            }
        }
    }
}
