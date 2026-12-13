import MetaCore
import SwiftUI

/// Auto-number tracks (NUM-01..03) with a live preview. Numbering is sequential in
/// the resolved order, so a detected intro takes the first number and Chapter 1 the
/// next — the "intro shift" is handled by construction. Detected chapter labels are
/// shown so the result can be verified before applying.
struct TrackNumberPanel: View {
    @Bindable var model: LibraryModel
    let close: () -> Void
    @State private var options = TrackNumberOptions()

    var body: some View {
        let proposals = model.previewTrackNumbers(options)
        let total = proposals.count
        let changing = model.trackNumberChangeCount(proposals, options: options)
        let blockReason = model.toolApplyBlockReason()

        return VStack(alignment: .leading, spacing: 12) {
            Text("Number \(model.targetScopeLabel(total))")
                .font(.headline)

            HStack(spacing: 20) {
                Stepper("Start at \(options.start)", value: $options.start, in: 0 ... 999)
                Stepper("Zero-pad to \(options.padding)", value: $options.padding, in: 0 ... 4)
            }
            Toggle("Write as n/total (e.g. 03/12)", isOn: $options.includeTotal)
            Toggle("Reorder by detected chapters", isOn: $options.reorderByDetected)

            Divider()

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(proposals) { proposal in
                        HStack(spacing: 10) {
                            Text(TrackNumberPlanner.formatted(
                                proposal.number, total: total, options: options
                            ))
                            .font(.callout.monospacedDigit())
                            .frame(width: 60, alignment: .leading)
                            Text(proposal.detectedLabel ?? "—")
                                .foregroundStyle(proposal
                                    .detectedLabel == nil ? .tertiary : .secondary)
                                .frame(width: 130, alignment: .leading)
                                .lineLimit(1)
                                .help(proposal.detectedLabel ?? "")
                            Text(proposal.fileName)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(proposal.fileName)
                        }
                        .font(.callout)
                        .accessibilityElement(children: .combine)
                        // No .accessibilityLabel here: on a combined row it hides the children's
                        // .help tooltips (checked on screen). VoiceOver reads the visible text, as
                        // in Rename.
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 220)

            HStack {
                Label(
                    "Sets the Track field. Review in the list, then Save.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                if let caption = blockReason ??
                    (changing == 0 ? String(localized: "No changes to apply.") : nil)
                {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Button("Close", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.applyTrackNumbers(proposals, options: options)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(blockReason != nil || changing == 0)
                .help(blockReason ?? "")
            }
        }
        .padding(20)
        .frame(minWidth: 640, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
        .closesOnEscape()
    }
}
