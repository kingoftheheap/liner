import AudioSplit
import SwiftUI
import TagSources

/// The Split by chapters step of Get Tags: a preview of the new files, then the split (SPL-01..06,
/// #61).
struct SplitChaptersView: View {
    let model: LibraryModel
    let release: SourceRelease
    let files: [URL]
    let fields: LibraryModel.ReleaseFieldOptions
    let cover: Data?
    let back: () -> Void
    let close: () -> Void

    @State private var plan: SplitPlan?
    @State private var folder: URL?
    @State private var errorText: String?
    @State private var progress = 0.0
    @State private var isSplitting = false
    @State private var work: Task<Void, Never>?
    @State private var orderIsKnown = true
    @State private var orderConfirmed = false
    @State private var order: [URL]
    @State private var suggestion: SplitOrder.Suggestion?
    @State private var isSuggesting = false

    init(model: LibraryModel, release: SourceRelease, files: [URL],
         fields: LibraryModel.ReleaseFieldOptions, cover: Data?,
         back: @escaping () -> Void, close: @escaping () -> Void)
    {
        self.model = model
        self.release = release
        self.files = files
        self.fields = fields
        self.cover = cover
        self.back = back
        self.close = close
        _order = State(initialValue: files)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Split by chapters").font(.callout).bold()
                Text(release.title).font(.caption).foregroundStyle(.secondary)
            }
            Text(
                "Joining, in this order: \(order.map(\.lastPathComponent).joined(separator: ", "))"
            )
            .font(.caption).foregroundStyle(.secondary)
            .lineLimit(orderIsKnown ? 3 : 8)
            .help(order.map(\.lastPathComponent).joined(separator: "\n"))

            if !orderIsKnown, plan != nil {
                if let suggestion {
                    Label(
                        "The file names and Track tags don't give an order, so it was worked out from where the chapter cuts land. After splitting, listen to the start of a few new files; if a chapter starts in the wrong place, delete the new folder.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "In this order every chapter cut lands in a pause, and the cuts move by the same amount to within \(suggestion.spread, format: .number.precision(.fractionLength(1))) s. In the next best order they differ by \(suggestion.nextSpread, format: .number.precision(.fractionLength(1))) s."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(
                        "The file names and Track tags don't give an order, so these are sorted by name. In the wrong order, every chapter would be cut in the wrong place.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    // Name order has no evidence behind it, so it is confirmed before splitting.
                    Toggle("This order is right", isOn: $orderConfirmed).disabled(isSplitting)
                        .help(
                            "If it isn't, go back, cancel, and number the files in the Track field first."
                        )
                }
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if let plan {
                if plan.needsCare {
                    Label("Most cuts have no clear pause. This may be a different edition.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
                partsList(plan)
            } else {
                Spacer()
            }
            if plan == nil, errorText == nil, isSuggesting {
                ProgressView("Working out the order…", value: progress)
            } else if plan == nil, errorText == nil {
                ProgressView("Finding pauses near each chapter…", value: progress)
            } else if isSplitting {
                ProgressView("Writing the new files…", value: progress)
            }
            footer
        }
        .onAppear(perform: findCuts)
        .onDisappear { work?.cancel() }
    }

    private func partsList(_ plan: SplitPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("New file").frame(maxWidth: .infinity, alignment: .leading)
                Text("Moved").frame(width: 60, alignment: .trailing)
                    .help("How far the cut moved from the listed time, to reach a pause")
                Text("Starts").frame(width: 65, alignment: .trailing)
                Text("Length").frame(width: 65, alignment: .trailing)
            }
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityHidden(true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(plan.parts) { part in
                        HStack(spacing: 10) {
                            Text(part.fileName).lineLimit(1).truncationMode(.middle)
                                .help(part.fileName)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let pause = part.pause, pause != .clear {
                                Label(pause == .none ? String(localized: "No pause found")
                                    : String(localized: "No clear pause"),
                                    systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange)
                                    .help("Check the start of this file after splitting.")
                            }
                            Text(moved(part)).frame(width: 60, alignment: .trailing)
                                .foregroundStyle(.secondary)
                            Text(SplitErrorMessage.clock(part.start)).frame(
                                width: 65,
                                alignment: .trailing
                            )
                            Text(SplitErrorMessage.clock(part.length)).frame(
                                width: 65,
                                alignment: .trailing
                            )
                            .foregroundStyle(.secondary)
                        }
                        .font(.callout.monospacedDigit())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(spoken(part))
                    }
                }
            }
            .frame(minHeight: 180)
            if let folder {
                HStack {
                    Text(
                        "\(CountText.files(plan.sources.count)) → \(CountText.files(plan.parts.count)) in “\(folder.lastPathComponent)”"
                    )
                    .lineLimit(1).truncationMode(.middle).help(folder.path)
                    Button("Change…", action: chooseFolder).disabled(isSplitting)
                }
                .font(.callout)
            }
            Text(
                "Originals are not changed. Listen to the start of a few new files before deleting them."
            )
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Back") { work?.cancel(); back() }.disabled(isSplitting)
            Button("Cancel", role: .cancel) { work?.cancel(); close() }
                .keyboardShortcut(.cancelAction)
            Button("Split", action: split)
                .keyboardShortcut(.defaultAction)
                .disabled(plan == nil || isSplitting
                    || !(orderIsKnown || suggestion != nil || orderConfirmed))
        }
    }

    private func findCuts() {
        orderIsKnown = model.fileOrderIsKnown(files)
        folder = LibraryModel.splitFolder(for: release, files: order)
        work = Task {
            do {
                if !orderIsKnown {
                    isSuggesting = true
                    defer { isSuggesting = false }
                    let result = try await model.suggestSplitOrder(release, files: files) { value in
                        Task { @MainActor in progress = value }
                    }
                    order = result?.files ?? files
                    suggestion = result
                    progress = 0
                    folder = LibraryModel.splitFolder(for: release, files: order)
                }
                plan = try await model.planSplit(release, files: order) { value in
                    Task { @MainActor in progress = value }
                }
            } catch is CancellationError {
            } catch {
                errorText = SplitErrorMessage.text(for: error)
            }
        }
    }

    private func split() {
        guard let plan, let folder else { return }
        errorText = nil
        progress = 0
        isSplitting = true
        work = Task {
            do {
                try await model.performSplit(plan, release: release, fields: fields, cover: cover,
                                             folder: folder)
                { value in Task { @MainActor in progress = value } }
                close()
            } catch is CancellationError {
            } catch {
                errorText = SplitErrorMessage.text(for: error)
            }
            isSplitting = false
        }
    }

    private func chooseFolder() {
        guard let folder else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = String(localized: "Choose where to put the new folder")
        if panel.runModal() == .OK, let url = panel.url {
            self.folder = ChapterSplitter
                .freeName(url.appendingPathComponent(folder.lastPathComponent))
        }
    }

    /// One VoiceOver sentence for a row.
    private func spoken(_ part: SplitPart) -> String {
        let start = SplitErrorMessage.clock(part.start)
        let length = SplitErrorMessage.clock(part.length)
        var text = String(localized: "\(part.fileName), starts at \(start), length \(length)")
        if part.pause == PauseResult.none {
            text += ", " + String(localized: "No pause found")
        } else if part.pause == .unclear {
            text += ", " + String(localized: "No clear pause")
        }
        return text
    }

    private func moved(_ part: SplitPart) -> String {
        part.pause == nil ? "" : String(format: "%+.1f s", part.start - part.listedStart)
    }
}
