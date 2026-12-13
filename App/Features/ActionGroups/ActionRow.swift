import MetaCore
import SwiftUI

/// One editable action inside a group. Shows a type label plus inline controls for that
/// action's parameters; every edit reconstructs the `Action` and calls `onCommit` so the
/// group is persisted. Merge/split expose two field slots (the engine supports more).
struct ActionRow: View {
    @Binding var action: Action
    let onCommit: () -> Void
    /// Removes this action; nil for read-only rows (the built-in example).
    var onRemove: (() -> Void)?

    var body: some View {
        // The title sits above the controls, so every row's controls start at the same x
        // and get the row's full width: a title column beside them pushed Merge Fields
        // and Split Field past the panel's right edge at its default width.
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(action.title)
                    .font(.callout.weight(.medium))
                Spacer(minLength: 8)
                if let onRemove {
                    IconButton(
                        "Remove \(action.title)",
                        systemImage: "minus.circle",
                        help: "Remove this action",
                        action: onRemove
                    )
                    .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                controls
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: action) { _, _ in onCommit() }
    }

    @ViewBuilder private var controls: some View {
        switch action {
        case let .setValue(key, value):
            fieldPicker("Field", key) { action = .setValue(key: $0, value: value) }
            textField("Value, or a pattern like %artist% - %album%", value) {
                action = .setValue(key: key, value: $0)
            }
            .help(
                "%field% inserts that field's value, e.g. %artist%, %album%, %track%, %narrator%. A file where every %field% is empty is left as it is."
            )

        case let .changeCase(key, letterCase):
            fieldPicker("Field", key) { action = .changeCase(key: $0, letterCase: letterCase) }
            Picker("Case", selection: Binding(
                get: { letterCase }, set: { action = .changeCase(key: key, letterCase: $0) }
            )) {
                ForEach(LetterCase.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden().fixedSize()

        case let .findReplace(key, find, replace, regex, ci, gr, whole):
            fieldPicker("Field", key) {
                action = .findReplace(
                    key: $0, find: find, replace: replace, regex: regex,
                    caseInsensitive: ci, groupReferences: gr, wholeField: whole
                )
            }
            textField("Find", find) {
                action = .findReplace(
                    key: key, find: $0, replace: replace, regex: regex,
                    caseInsensitive: ci, groupReferences: gr, wholeField: whole
                )
            }
            textField("Replace", replace) {
                action = .findReplace(
                    key: key, find: find, replace: $0, regex: regex,
                    caseInsensitive: ci, groupReferences: gr, wholeField: whole
                )
            }
            Toggle("Regex", isOn: Binding(get: { regex }, set: {
                action = .findReplace(
                    key: key, find: find, replace: replace, regex: $0,
                    caseInsensitive: ci, groupReferences: gr, wholeField: whole
                )
            }))
            Toggle("Whole field only", isOn: Binding(get: { whole ?? false }, set: {
                action = .findReplace(
                    key: key, find: find, replace: replace, regex: regex,
                    caseInsensitive: ci, groupReferences: gr, wholeField: $0 ? true : nil
                )
            }))

        case let .copyField(from, to, move):
            fieldPicker("From", from) { action = .copyField(from: $0, to: to, move: move) }
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            fieldPicker("To", to) { action = .copyField(from: from, to: $0, move: move) }
            Toggle("Move", isOn: Binding(
                get: { move }, set: { action = .copyField(from: from, to: to, move: $0) }
            ))

        case let .importFromMask(pattern):
            textField("%track% - %title%", pattern) { action = .importFromMask(pattern: $0) }

        case let .removeField(key):
            fieldPicker("Field", key) { action = .removeField(key: $0) }

        case let .mergeFields(sources, into, separator):
            let a = sources.first ?? TagKey.artist
            let b = sources.count > 1 ? sources[1] : TagKey.album
            fieldPicker("Source", a) { action = .mergeFields(
                sources: [$0, b],
                into: into,
                separator: separator
            ) }
            fieldPicker("Source", b) { action = .mergeFields(
                sources: [a, $0],
                into: into,
                separator: separator
            ) }
            Text(verbatim: "→").foregroundStyle(.tertiary)
            fieldPicker("Into", into) { action = .mergeFields(
                sources: [a, b],
                into: $0,
                separator: separator
            ) }
            textField("Separator", separator) {
                action = .mergeFields(sources: [a, b], into: into, separator: $0)
            }.frame(width: 64)

        case let .splitField(key, separator, into):
            let a = into.first ?? TagKey.artist
            let b = into.count > 1 ? into[1] : TagKey.title
            fieldPicker("Field", key) { action = .splitField(
                key: $0,
                separator: separator,
                into: [a, b]
            ) }
            textField("Separator", separator) {
                action = .splitField(key: key, separator: $0, into: [a, b])
            }.frame(width: 64)
            Text(verbatim: "→").foregroundStyle(.tertiary)
            fieldPicker("Into", a) { action = .splitField(
                key: key,
                separator: separator,
                into: [$0, b]
            ) }
            fieldPicker("Into", b) { action = .splitField(
                key: key,
                separator: separator,
                into: [a, $0]
            ) }

        case let .importCover(filename):
            textField("cover.jpg", filename) { action = .importCover(filename: $0) }
        }
    }

    private func fieldPicker(_ title: LocalizedStringKey, _ selected: String,
                             _ set: @escaping (String) -> Void) -> some View
    {
        Picker(title, selection: Binding(get: { selected }, set: set)) {
            ForEach(ColumnSpec.candidates, id: \.key) { Text($0.label).tag($0.key) }
        }
        .labelsHidden().fixedSize()
    }

    private func textField(
        _ prompt: LocalizedStringKey, _ value: String, _ set: @escaping (String) -> Void
    ) -> some View {
        TextField(prompt, text: Binding(get: { value }, set: set))
            .textFieldStyle(.roundedBorder)
    }
}

extension Action {
    /// The action's name in the Saved Edits "Add Action" menu and in its row, in Title
    /// Case to match Quick Actions.
    var title: String {
        switch self {
        case .setValue: String(localized: "Set Value")
        case .changeCase: String(localized: "Change Case")
        case .findReplace: String(localized: "Find & Replace")
        case .copyField: String(localized: "Copy / Move Field")
        case .importFromMask: String(localized: "Import from Filename")
        case .removeField: String(localized: "Remove Field")
        case .mergeFields: String(localized: "Merge Fields")
        case .splitField: String(localized: "Split Field")
        case .importCover: String(localized: "Import Cover")
        }
    }

    /// One new action of each kind, in "Add Action" menu order, with starting values.
    static let newActionTemplates: [Action] = [
        .setValue(key: TagKey.title, value: ""),
        .changeCase(key: TagKey.title, letterCase: .title),
        .findReplace(
            key: TagKey.title, find: "", replace: "",
            regex: false, caseInsensitive: false, groupReferences: false
        ),
        .copyField(from: TagKey.artist, to: TagKey.albumArtist, move: false),
        .importFromMask(pattern: "%track% - %title%"),
        .removeField(key: TagKey.comment),
        .mergeFields(
            sources: [TagKey.artist, TagKey.album],
            into: TagKey.comment,
            separator: " - "
        ),
        .splitField(key: TagKey.title, separator: " - ", into: [TagKey.artist, TagKey.title]),
        .importCover(filename: "cover.jpg"),
    ]
}
