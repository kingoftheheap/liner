import AppKit
import MetaCore
import SwiftUI

/// Auto-number tracks (NUM-01..03) with a live preview. Numbering is sequential in
/// the resolved order, so a detected intro takes the first number and Chapter 1 the
/// next — the "intro shift" is handled by construction. Detected chapter labels are
/// shown so the result can be verified before applying. Disc numbers (NUM-02) are one
/// number for all files, or one per folder with track numbers restarting on each disc.
struct TrackNumberPanel: View {
    @Bindable var model: LibraryModel
    let close: () -> Void
    @State private var options = TrackNumberOptions()

    var body: some View {
        let proposals = model.previewTrackNumbers(options)
        let changing = model.trackNumberChangeCount(proposals, options: options)
        let blockReason = model.toolApplyBlockReason()
        let discCount = Set(proposals.compactMap(\.disc)).count
        let showsDisc = options.discMode != .keep

        return VStack(alignment: .leading, spacing: 12) {
            Text("Number \(model.targetScopeLabel(proposals.count))")
                .font(.headline)

            HStack(spacing: 20) {
                Stepper("Start at \(options.start)", value: $options.start, in: 0 ... 999)
                Stepper("Zero-pad to \(options.padding)", value: $options.padding, in: 0 ... 4)
            }
            HStack {
                Toggle("Write as n/total (e.g. 03/12)", isOn: $options.includeTotal)
                if options.includeTotal {
                    totalField(
                        "Track total",
                        value: $options.trackTotal,
                        placeholder: options.discMode == .perFolder
                            ? String(localized: "Auto (per disc)")
                            : String(localized: "Auto (\(proposals.count))")
                    )
                }
            }
            Toggle("Reorder by detected chapters", isOn: $options.reorderByDetected)

            Divider()

            Picker("Disc", selection: $options.discMode) {
                Text("Don't change").tag(DiscMode.keep)
                Text("Same for all").tag(DiscMode.same)
                Text("One per folder").tag(DiscMode.perFolder)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help(
                "One per folder makes each folder a disc, numbered in list order, and starts track numbers again on each disc."
            )
            if showsDisc {
                HStack(spacing: 20) {
                    if options.discMode == .same {
                        Stepper("Disc \(options.disc)", value: $options.disc, in: 1 ... 99)
                    }
                    Toggle("Write disc as n/total", isOn: $options.includeDiscTotal)
                    if options.includeDiscTotal {
                        totalField(
                            "Disc total",
                            value: $options.discTotal,
                            placeholder: options.discMode == .perFolder
                                ? String(localized: "Auto (\(discCount))")
                                : String(localized: "None")
                        )
                    }
                }
            }

            Divider()

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(proposals) { proposal in
                        HStack(spacing: 10) {
                            if showsDisc {
                                Text(TrackNumberPlanner.discText(proposal) ?? "")
                                    .font(.callout.monospacedDigit())
                                    .frame(width: 44, alignment: .leading)
                            }
                            Text(TrackNumberPlanner.trackText(proposal, options: options))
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
                    showsDisc
                        ? "Sets the Track and Disc fields. Review in the list, then Save."
                        : "Sets the Track field. Review in the list, then Save.",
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
                    // End editing in a total field first. A typed total not yet confirmed with
                    // Return is committed, and ⌘Z then undoes the Apply: while a text field in a
                    // tool panel is being edited, Undo goes to that field (UndoRouting).
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    model.applyTrackNumbers(model.previewTrackNumbers(options), options: options)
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

    /// A number field for a typed total (NUM-03); empty means the automatic total shown as
    /// the placeholder.
    private func totalField(_ label: LocalizedStringKey, value: Binding<Int?>,
                            placeholder: String) -> some View
    {
        TextField(label, value: value, format: .number, prompt: Text(placeholder))
            .labelsHidden()
            .frame(width: 110)
            .accessibilityLabel(Text(label))
    }
}
