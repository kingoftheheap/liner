import MetaCore
import SwiftUI

/// One-off transforms over the selection with a live before→after preview, applied
/// into the editing model (dirty → Save). Covers import-from-filename (IMP),
/// copy/move field→field (CPY), case conversion and find & replace (QA).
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
    @State private var targetKey = TagKey.title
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
        let before: String
        let after: String
        let edits: [QuickActionPlanner.FieldEdit]
    }

    var body: some View {
        let rows = plan()
        let hasChange = rows.contains { $0.before != $0.after }
        let blockReason = model.toolApplyBlockReason()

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
                    "Edits the field(s) shown. Review in the list, then Save.",
                    systemImage: "info.circle"
                )
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let caption = blockReason ??
                    (hasChange ? nil : String(localized: "No changes to apply."))
                {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Button("Close", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.applyFieldEdits(rows.flatMap { row in
                        row.edits.map { (url: row.url, key: $0.key, values: $0.values) }
                    })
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
                fieldPicker("Field", $targetKey)
                Picker("Case", selection: $letterCase) {
                    ForEach(LetterCase.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                Spacer()
            }
        case .findReplace:
            VStack(spacing: 8) {
                HStack {
                    fieldPicker("Field", $targetKey)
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

    private func fieldPicker(_ label: LocalizedStringKey, _ binding: Binding<String>) -> some View {
        Picker(label, selection: binding) {
            ForEach(ColumnSpec.candidates, id: \.key) { Text($0.label).tag($0.key) }
        }
        .fixedSize()
    }

    private func plan() -> [Row] {
        let targets = model.actionTargets
        switch action {
        case .importFilename:
            // Compile the pattern once, not once per file per keystroke (#18).
            let importer = FilenameImportPattern(pattern)
            let compiled = importer.compiled()
            return targets.map { track in
                let edits = (compiled?.parse(importer.text(for: track.url)) ?? [:])
                    .map { (key: $0.key, values: [$0.value]) }
                    .sorted { $0.key < $1.key }
                let summary = edits.map { "\($0.key)=\($0.values.joined(separator: "; "))" }
                    .joined(separator: ", ")
                return Row(
                    id: "\(track.url.path)#import", url: track.url, fileName: track.fileName,
                    before: "", after: summary, edits: edits
                )
            }

        case .copyField where sourceKey == Self.patternSource:
            return targets.map { track in
                previewRow(
                    track, key: destKey,
                    edits: QuickActionPlanner.formatField(
                        pattern: copyPattern, into: destKey, tags: track.tags
                    )
                )
            }

        case .copyField:
            return targets.flatMap { track -> [Row] in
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
            }

        case .changeCase:
            return targets.map { track in
                previewRow(
                    track, key: targetKey,
                    edits: QuickActionPlanner.changeCase(
                        targetKey,
                        to: letterCase,
                        tags: track.tags
                    )
                )
            }

        case .findReplace:
            // Compile the regex once, reused across the whole selection (#18).
            let replacer = TextTransform.Replacer(
                find: findText, replace: replaceText, regex: useRegex,
                caseInsensitive: caseInsensitive, groupReferences: useRegex && groupReferences,
                wholeField: wholeField
            )
            return targets.map { track in
                previewRow(
                    track, key: targetKey,
                    edits: QuickActionPlanner.findReplace(
                        key: targetKey,
                        replacer: replacer,
                        tags: track.tags
                    )
                )
            }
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
            before: display(current), after: display(after), edits: edits
        )
    }

    private func display(_ values: [String]) -> String {
        values.joined(separator: "; ")
    }
}
