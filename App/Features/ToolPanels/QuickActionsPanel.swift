import MetaCore
import SwiftUI

/// One-off transforms over the selection with a live before→after preview, applied
/// into the editing model (dirty → Save). Covers import-from-filename (IMP),
/// copy/move field→field and patterns (CPY), case conversion and find & replace (QA).
/// Case and find & replace work on several fields at once, or on filenames (QA-01/04),
/// which are renamed on Apply with backups, as in Rename.
struct QuickActionsPanel: View {
    @Bindable var model: LibraryModel
    let close: () -> Void

    enum Action: CaseIterable, Identifiable {
        case importFilename
        case copyField
        case changeCase
        case findReplace
        var id: Self {
            self
        }

        /// The segment label.
        var label: String {
            switch self {
            case .importFilename: String(localized: "Import from Filename")
            case .copyField: String(localized: "Copy Field")
            case .changeCase: String(localized: "Change Case")
            case .findReplace: String(localized: "Find & Replace")
            }
        }
    }

    @State private var action: Action = .importFilename
    @State private var pattern = "%track% - %title%"
    @State private var sourceKey = TagKey.artist
    /// Copy Field's From is a pattern (CPY-02) when `sourceKey` is this value.
    private static let patternSource = "\u{0}pattern"
    @State private var copyPattern = "%artist% - %album%"
    @State private var destKey = TagKey.albumArtist
    @State private var moveField = false
    /// Fields that Change Case and Find & Replace edit, in field-list order.
    @State private var targetKeys: [String] = [TagKey.title]
    /// Change Case and Find & Replace act on filenames instead of fields.
    @State private var onFilenames = false
    @State private var letterCase: LetterCase = .title
    @State private var findText = ""
    @State private var replaceText = ""
    @State private var useRegex = false
    @State private var caseInsensitive = false
    @State private var groupReferences = false
    @State private var wholeField = false
    @FocusState private var firstFieldFocused: Bool

    private struct Row: Identifiable {
        let id: String // unique per (file, shown field) — a file can yield two rows (#21)
        let url: URL
        let fileName: String
        /// The field this row shows, when the preview shows more than one field.
        var field: String?
        let before: String
        let after: String
        let edits: [QuickActionPlanner.FieldEdit]
    }

    var body: some View {
        let (rows, timedOut) = plan()
        let showsField = Set(rows.compactMap(\.field)).count > 1
        let hasChange = rows.contains { $0.before != $0.after }
        let renames = renamesFiles
        let blockReason = model.toolApplyBlockReason() ?? (renames && model.canSave
            ? String(localized: "Save your changes (⌘S) first: renaming reloads the files.")
            : nil)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Applies to \(model.targetScopeLabel(model.actionTargets.count))")
                .font(.headline)

            Picker("Action", selection: $action) {
                ForEach(Action.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            controls

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { row in
                        HStack(spacing: 10) {
                            Text(row.fileName)
                                .frame(width: 190, alignment: .leading)
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(.secondary)
                                .help(row.fileName)
                            if showsField {
                                Text(row.field ?? "")
                                    .frame(width: 90, alignment: .leading).lineLimit(1)
                                    .foregroundStyle(.secondary)
                            }
                            Text(row.before.isEmpty ? "—" : row.before)
                                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                                .help(row.before)
                            Image(systemName: "arrow.right").font(.caption)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Text(row.after.isEmpty ? "—" : row.after)
                                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                                .foregroundStyle(row.before == row.after ? .secondary : .primary)
                                .help(row.after)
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
            .frame(minHeight: 200)

            HStack {
                Label(
                    renames
                        ? "Renames the files on Apply. Each original is backed up first."
                        : "Edits the field(s) shown. Review in the list, then Save.",
                    systemImage: "info.circle"
                )
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let caption = blockReason ?? (timedOut
                    ?
                    String(
                        localized: "The pattern took too long and was stopped. Try a simpler one."
                    )
                    : hasChange ? nil : String(localized: "No changes to apply."))
                {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Button("Close", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    if renames {
                        let transform = stemTransform
                        Task { await model.performFilenameEdit(transform) }
                    } else {
                        model.applyFieldEdits(rows.flatMap { row in
                            row.edits.map { (url: row.url, key: $0.key, values: $0.values) }
                        })
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(blockReason != nil || !hasChange)
                .help(blockReason ?? "")
            }
        }
        .padding(20)
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .defaultFocus($firstFieldFocused, true)
        .onChange(of: action) { firstFieldFocused = true }
        .closesOnEscape()
    }

    @ViewBuilder private var controls: some View {
        switch action {
        case .importFilename:
            TextField("Pattern, e.g. %track% - %title%", text: $pattern)
                .textFieldStyle(.roundedBorder)
                .focused($firstFieldFocused)
            Text(
                "Tokens: %title% %artist% %album% %albumartist% %track% %year% %genre%. A “/” also matches the parent folder."
            )
            .font(.caption).foregroundStyle(.secondary)
        case .copyField:
            HStack {
                Picker("From", selection: $sourceKey) {
                    ForEach(ColumnSpec.candidates, id: \.key) { Text($0.label).tag($0.key) }
                    Divider()
                    Text("Pattern…").tag(Self.patternSource)
                }
                .fixedSize()
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                fieldPicker("To", $destKey)
                Spacer()
                Toggle("Move (clear source)", isOn: $moveField)
                    .disabled(sourceKey == Self.patternSource)
            }
            if sourceKey == Self.patternSource {
                TextField("Pattern, e.g. %artist% - %album%", text: $copyPattern)
                    .textFieldStyle(.roundedBorder)
                    .focused($firstFieldFocused)
                Text(
                    "%field% inserts that field's value: %artist% %album% %albumartist% %track% %year% %genre% %narrator% … Files where every %field% is empty are skipped."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        case .changeCase:
            HStack {
                targetChooser
                Picker("Case", selection: $letterCase) {
                    ForEach(LetterCase.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                Spacer()
            }
        case .findReplace:
            VStack(spacing: 8) {
                HStack {
                    targetChooser
                    Spacer()
                    Toggle("Regex", isOn: $useRegex)
                    Toggle("Ignore case", isOn: $caseInsensitive)
                    Toggle("Whole field only", isOn: $wholeField)
                    Toggle("Use $1 groups", isOn: $groupReferences)
                        .disabled(!useRegex)
                        .help(
                            "Interpret the Replace field as a template where $1 inserts capture group 1. Off: $ and \\ are literal."
                        )
                }
                HStack {
                    TextField("Find", text: $findText).textFieldStyle(.roundedBorder)
                        .focused($firstFieldFocused)
                    TextField("Replace", text: $replaceText).textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    /// Fields or filenames, and which fields (QA-04).
    private var targetChooser: some View {
        HStack {
            Picker("Apply to", selection: $onFilenames) {
                Text("Fields").tag(false)
                Text("Filename").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if !onFilenames {
                Menu {
                    ForEach(ColumnSpec.candidates, id: \.key) { field in
                        Toggle(field.label, isOn: Binding(
                            get: { targetKeys.contains(field.key) },
                            set: { on in
                                var chosen = Set(targetKeys)
                                if on { chosen.insert(field.key) } else { chosen.remove(field.key) }
                                targetKeys = ColumnSpec.candidates.map(\.key)
                                    .filter(chosen.contains)
                            }
                        ))
                    }
                } label: {
                    Text(targetKeys.isEmpty
                        ? String(localized: "Choose Fields")
                        : targetKeys.map { ColumnSpec.label(forKey: $0) ?? $0 }
                        .joined(separator: ", "))
                }
                .fixedSize()
                .help("The fields to change. Choose several to change them all at once.")
            }
        }
    }

    /// True when Apply renames files rather than editing fields.
    private var renamesFiles: Bool {
        onFilenames && (action == .changeCase || action == .findReplace)
    }

    /// The change made to each filename (without extension) in filename mode.
    private var stemTransform: (String) -> String {
        switch action {
        case .findReplace:
            let replacer = currentReplacer
            return { replacer.apply($0) }
        default:
            let letterCase = letterCase
            return { TextTransform.changeCase($0, to: letterCase) }
        }
    }

    private var currentReplacer: TextTransform.Replacer {
        TextTransform.Replacer(
            find: findText, replace: replaceText, regex: useRegex,
            caseInsensitive: caseInsensitive, groupReferences: useRegex && groupReferences,
            wholeField: wholeField
        )
    }

    private func fieldPicker(_ label: LocalizedStringKey, _ binding: Binding<String>) -> some View {
        Picker(label, selection: binding) {
            ForEach(ColumnSpec.candidates, id: \.key) { Text($0.label).tag($0.key) }
        }
        .fixedSize()
    }

    /// The preview rows, and whether a regex ran out of time while making them (#35, #36).
    private func plan() -> (rows: [Row], timedOut: Bool) {
        let targets = model.actionTargets
        switch action {
        case .importFilename:
            // Compile the pattern once, not once per file per keystroke (#18).
            let importer = FilenameImportPattern(pattern)
            let compiled = importer.compiled()
            let rows = targets.map { track in
                let edits = (compiled?.parse(importer.text(for: track.url)) ?? [:])
                    .map { (key: $0.key, values: [$0.value]) }
                    .sorted { $0.key < $1.key }
                let summary = edits.map { "\($0.key)=\(display($0.values))" }
                    .joined(separator: ", ")
                return Row(
                    id: "\(track.url.path)#import", url: track.url, fileName: track.fileName,
                    before: "", after: summary, edits: edits
                )
            }
            return (rows, compiled?.timedOut ?? false)

        case .copyField where sourceKey == Self.patternSource:
            return (targets.map { track in
                previewRow(
                    track, key: destKey,
                    edits: QuickActionPlanner.formatField(
                        pattern: copyPattern, into: destKey, tags: track.tags
                    )
                )
            }, false)

        case .copyField:
            return (targets.flatMap { track -> [Row] in
                let edits = QuickActionPlanner.copyField(
                    from: sourceKey, to: destKey, move: moveField, tags: track.tags
                )
                var rows = [previewRow(
                    track,
                    key: destKey,
                    edits: edits.filter { $0.key == destKey }
                )]
                // Move clears the source — show that destructive half too (#21).
                if let clear = edits.first(where: { $0.key == sourceKey && $0.key != destKey }) {
                    rows.append(previewRow(track, key: sourceKey, edits: [clear]))
                }
                return rows
            }, false)

        case .changeCase, .findReplace:
            // Compile the regex once, reused across the whole selection (#18).
            let replacer = currentReplacer
            if onFilenames {
                let transform: (String) -> String = action == .findReplace
                    ? { replacer.apply($0) } : stemTransform
                let rows = model.previewFilenameEdit(transform).map { proposal in
                    Row(
                        id: "\(proposal.source.path)#filename", url: proposal.source,
                        fileName: proposal.sourceName, before: proposal.sourceName,
                        after: proposal.problem.map {
                            String(localized: "Can't rename: \($0)")
                        } ?? proposal.destinationName,
                        edits: []
                    )
                }
                return (rows, replacer.timedOut)
            }
            let rows = targets.flatMap { track in
                targetKeys.map { key in
                    previewRow(
                        track, key: key,
                        edits: action == .changeCase
                            ? QuickActionPlanner.changeCase(key, to: letterCase, tags: track.tags)
                            : QuickActionPlanner.findReplace(
                                key: key, replacer: replacer, tags: track.tags
                            )
                    )
                }
            }
            return (rows, replacer.timedOut)
        }
    }

    /// Before→after row for a transform whose visible field is `key`: before is the
    /// current value(s), after is the planned edit for `key` (or unchanged if none).
    private func previewRow(
        _ track: LoadedTrack, key: String, edits: [QuickActionPlanner.FieldEdit]
    ) -> Row {
        let current = track.tags.all(key)
        let after = edits.first { $0.key == key }?.values ?? current
        return Row(
            id: "\(track.url.path)#\(key)", url: track.url, fileName: track.fileName,
            field: ColumnSpec.label(forKey: key) ?? key,
            before: display(current), after: display(after), edits: edits
        )
    }

    private func display(_ values: [String]) -> String {
        VisibleText.shown(MultiValue.join(values)) // invisible characters as symbols (#52)
    }
}
