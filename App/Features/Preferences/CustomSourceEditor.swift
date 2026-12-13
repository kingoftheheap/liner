import MetaCore
import SwiftUI
import TagSources

/// A placeholder path ("value") used to seed a freshly added cover/filter row so its
/// `ValuePath` (non-optional by type) has something to hold before the user types their
/// own. Force-try is safe here: the literal has no brackets and isn't empty, so
/// `ValuePath.init` can't throw for it.
private let placeholderValuePath = try! ValuePath("value")

private func errorText(_ error: SourceDefinitionError) -> some View {
    Text(error.description)
        .font(.caption2)
        .foregroundStyle(.red)
}

/// Full editor for one custom source definition (M7c, SRC-03): identity, the search and
/// release requests (URL template, headers, results path/filter, field mappings), cover,
/// and auth. Every edit writes straight back through `definition` — `CustomSourceList`
/// is the one that persists it via `LibraryModel.saveDefinition`, so a half-finished,
/// currently-invalid definition still isn't lost.
struct CustomSourceEditor: View {
    @Bindable var model: LibraryModel
    @Binding var definition: SourceDefinition

    /// `nonisolated` because `View` is `@MainActor`-isolated in Swift 6, which would
    /// otherwise make these immutable tables unreachable from the nonisolated test suite.
    nonisolated static let searchFields: [(key: String, label: String)] = [
        ("id", "ID"), ("title", "Title"), ("artist", "Artist"), ("date", "Date"),
        ("trackCount", "Track Count"),
    ]
    nonisolated static let releaseFields: [(key: String, label: String)] = [
        ("title", "Title"), ("artist", "Artist"), ("date", "Date"),
        ("track.position", "Track Position"), ("track.title", "Track Title"),
        ("track.artist", "Track Artist"), ("track.disc", "Disc Number"),
    ]

    private var errors: [SourceDefinitionError] {
        model.validationErrors(for: definition)
    }

    var body: some View {
        Form {
            Section("Identity") {
                LabeledContent("ID") {
                    Text(definition.id)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                TextField("Display name", text: $definition.displayName)
                    .textFieldStyle(.roundedBorder)
                ForEach(identityErrors.indices, id: \.self) { errorText(identityErrors[$0]) }

                // Only the box is 100 pt; a width on the whole field squeezed the label (#51).
                LabeledContent("Seconds between requests") {
                    TextField(
                        "Seconds between requests", value: $definition.minRequestInterval,
                        format: .number
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)
                }
                ForEach(intervalErrors.indices, id: \.self) { errorText(intervalErrors[$0]) }
            }

            RequestSpecEditor(
                section: .search, spec: $definition.search,
                allowedFields: Self.searchFields, placeholderHint: "{query}", errors: errors
            )
            RequestSpecEditor(
                section: .release, spec: $definition.release,
                allowedFields: Self.releaseFields, placeholderHint: "{id}", errors: errors
            )

            CoverSection(cover: $definition.cover)
            AuthSection(
                model: model, auth: $definition.auth, sourceID: definition.id, errors: errors
            )
            CustomSourceTesterPanel(model: model, definition: definition)
        }
        .formStyle(.grouped)
    }

    private var identityErrors: [SourceDefinitionError] {
        errors.filter {
            switch $0 {
            case .missingID, .invalidID, .duplicateID, .missingDisplayName: true
            default: false
            }
        }
    }

    private var intervalErrors: [SourceDefinitionError] {
        errors.filter {
            if case .minRequestIntervalTooLow = $0 {
                true
            } else {
                false
            }
        }
    }
}

/// One request section (search or release): URL template, headers, results path/filter,
/// and the fixed-vocabulary field mappings for that section.
private struct RequestSpecEditor: View {
    let section: SourceDefinitionError.Section
    @Binding var spec: RequestSpec
    let allowedFields: [(key: String, label: String)]
    let placeholderHint: String
    let errors: [SourceDefinitionError]

    var body: some View {
        Section(section == .search ? "Search Request" : "Release Request") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("URL template", text: $spec.urlTemplate)
                    .textFieldStyle(.roundedBorder)
                Text("Must use https:// and include \(placeholderHint).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(urlErrors.indices, id: \.self) { errorText(urlErrors[$0]) }
            }

            DisclosureGroup("Headers (\(spec.headers.count))") {
                StringDictionaryRows(entries: $spec.headers, kind: "Header")
            }

            VStack(alignment: .leading, spacing: 4) {
                ValuePathField(
                    prompt: "Results path, e.g. results[]",
                    path: $spec.resultsPath,
                    allowsEmpty: true
                )
                ForEach(resultsPathErrors.indices, id: \.self) { errorText(resultsPathErrors[$0]) }
            }

            DisclosureGroup("Results Filter (\(spec.resultsFilter.count))") {
                Text(
                    "Filters only the array results path resolves — field paths below still see the full response."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                FilterRows(filters: $spec.resultsFilter)
                ForEach(filterErrors.indices, id: \.self) { errorText(filterErrors[$0]) }
            }

            ForEach(allowedFields, id: \.key) { field in
                FieldMappingRow(
                    label: field.label, fields: $spec.fields, key: field.key,
                    errors: fieldErrors(field.key)
                )
            }
        }
    }

    private var urlErrors: [SourceDefinitionError] {
        errors.filter {
            switch $0 {
            case let .insecureURLTemplate(errorSection, _): errorSection == section
            case let .secretInURLTemplate(errorSection): errorSection == section
            case let .unknownPlaceholder(errorSection, _): errorSection == section
            case .missingQueryPlaceholder: section == .search
            case .missingIDPlaceholder: section == .release
            default: false
            }
        }
    }

    private var resultsPathErrors: [SourceDefinitionError] {
        errors.filter {
            if case .missingResultsPathForTrackFields = $0 {
                section == .release
            } else {
                false
            }
        }
    }

    private var filterErrors: [SourceDefinitionError] {
        errors.filter {
            switch $0 {
            case let .resultsFilterPathHasWildcard(errorSection, _): errorSection == section
            case let .resultsFilterWithoutResultsPath(errorSection): errorSection == section
            default: false
            }
        }
    }

    private func fieldErrors(_ key: String) -> [SourceDefinitionError] {
        errors.filter {
            switch $0 {
            case let .unknownFieldKey(errorSection, errorKey):
                errorSection == section && errorKey == key
            case let .wildcardOutsideResultsPath(errorSection, errorKey):
                errorSection == section && errorKey == key
            case .missingSearchIDField: section == .search && key == "id"
            case let .invalidRegex(errorSection, errorKey, _):
                errorSection == section && errorKey == key
            default: false
            }
        }
    }
}

/// One field mapping row: shows the path text field always (blank = unmapped), and once a
/// path resolves, the fallback and transform chips for it. Clearing the path back to
/// blank removes the mapping entirely.
private struct FieldMappingRow: View {
    let label: String
    @Binding var fields: [String: FieldMapping]
    let key: String
    let errors: [SourceDefinitionError]

    private var isMapped: Bool {
        fields[key] != nil
    }

    private var pathBinding: Binding<ValuePath?> {
        Binding(
            get: { fields[key]?.path },
            set: { newPath in
                if let newPath {
                    var mapping = fields[key] ?? FieldMapping(path: newPath, transforms: [])
                    mapping.path = newPath
                    fields[key] = mapping
                } else {
                    fields.removeValue(forKey: key)
                }
            }
        )
    }

    private var transformsBinding: Binding<[ValueTransform]> {
        Binding(
            get: { fields[key]?.transforms ?? [] },
            set: { newTransforms in
                guard var mapping = fields[key] else { return }
                mapping.transforms = newTransforms
                fields[key] = mapping
            }
        )
    }

    private var fallbackBinding: Binding<String> {
        Binding(
            get: { fields[key]?.fallback ?? "" },
            set: { newValue in
                guard var mapping = fields[key] else { return }
                mapping.fallback = newValue.isEmpty ? nil : newValue
                fields[key] = mapping
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(label)
                    .font(.callout.weight(.medium))
                    .frame(width: 110, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    ValuePathField(
                        prompt: "e.g. collectionName", path: pathBinding, allowsEmpty: true
                    )
                    if isMapped {
                        TextField("Fallback (optional)", text: fallbackBinding)
                            .textFieldStyle(.roundedBorder)
                        TransformChipList(transforms: transformsBinding)
                    }
                }
            }
            ForEach(errors.indices, id: \.self) { errorText(errors[$0]) }
        }
        .padding(.vertical, 2)
    }
}

/// A text field backed by a `ValuePath?`: free typing is always shown, but the binding
/// only updates while the text parses. `allowsEmpty` controls whether clearing the text
/// sets the binding to nil (used for optional paths) or is simply ignored (required paths).
private struct ValuePathField: View {
    let prompt: String
    @Binding var path: ValuePath?
    var allowsEmpty: Bool
    @State private var text: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .onAppear { text = path?.description ?? "" }
                .onChange(of: text) { _, newValue in
                    if newValue.isEmpty {
                        if allowsEmpty {
                            path = nil
                        }
                        return
                    }
                    if let parsed = try? ValuePath(newValue) {
                        path = parsed
                    }
                }
            if !text.isEmpty, (try? ValuePath(text)) == nil {
                Text("Invalid path syntax")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }
}

/// Simple add/remove key-value rows, shared by request headers and `mapValues` tables.
private struct StringDictionaryRows: View {
    @Binding var entries: [String: String]
    let kind: String
    @State private var newKey = ""
    @State private var newValue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(entries.keys.sorted(), id: \.self) { key in
                HStack {
                    Text(key).font(.caption).frame(minWidth: 60, alignment: .leading)
                    Text(entries[key] ?? "").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    IconButton("Remove \(kind)", systemImage: "minus.circle") {
                        entries.removeValue(forKey: key)
                    }
                }
            }
            HStack {
                TextField("Key", text: $newKey).textFieldStyle(.roundedBorder).frame(width: 100)
                TextField("Value", text: $newValue).textFieldStyle(.roundedBorder)
                IconButton(
                    "Add \(kind)",
                    systemImage: "plus.circle",
                    help: newKey.isEmpty ? "Type a key first, then click to add." : "Add \(kind)"
                ) {
                    guard !newKey.isEmpty else { return }
                    entries[newKey] = newValue
                    newKey = ""
                    newValue = ""
                }
                .disabled(newKey.isEmpty)
            }
        }
    }
}

/// Rows for a `RequestSpec.resultsFilter` AND-list: path, operator, literal value.
///
/// Keyed by `rowIDs` (kept in lockstep with `filters` by `add`/`remove` below), not by
/// array index: `ForEach(filters.indices, id: \.self)` would let SwiftUI reuse a row's
/// view — including `ValuePathField`'s locally cached text — for whatever data shifts
/// into that index after an earlier row is deleted, showing stale text until touched.
private struct FilterRows: View {
    @Binding var filters: [FilterCondition]
    @State private var rowIDs: [UUID] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(zip(rowIDs, filters.indices)), id: \.0) { _, index in
                HStack {
                    ValuePathField(
                        prompt: "path",
                        path: Binding(
                            get: { filters[index].path },
                            set: {
                                if let newPath = $0 {
                                    filters[index].path = newPath
                                }
                            }
                        ),
                        allowsEmpty: false
                    )
                    .frame(width: 160)
                    Picker("Operator", selection: $filters[index].op) {
                        Text(verbatim: "=").tag(FilterOperator.equals)
                        Text(verbatim: "≠").tag(FilterOperator.notEquals)
                    }
                    .labelsHidden()
                    .fixedSize()
                    TextField("value", text: $filters[index].value)
                        .textFieldStyle(.roundedBorder)
                    IconButton("Remove Filter", systemImage: "minus.circle") { remove(at: index) }
                }
            }
            Button { add() } label: {
                Label("Add Filter", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        }
        .onAppear {
            if rowIDs.count != filters.count {
                rowIDs = filters.indices.map { _ in UUID() }
            }
        }
    }

    private func add() {
        filters.append(FilterCondition(path: placeholderValuePath, op: .equals, value: ""))
        rowIDs.append(UUID())
    }

    private func remove(at index: Int) {
        filters.remove(at: index)
        if rowIDs.indices.contains(index) {
            rowIDs.remove(at: index)
        }
    }
}

/// The ordered chip list for one field's transform pipeline: add from the closed
/// `TransformKind` set, reorder, edit parameters, or remove.
private struct TransformChipList: View {
    @Binding var transforms: [ValueTransform]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(transforms.indices, id: \.self) { index in
                TransformChip(
                    transform: $transforms[index],
                    isFirst: index == 0,
                    isLast: index == transforms.count - 1,
                    moveUp: { transforms.swapAt(index, index - 1) },
                    moveDown: { transforms.swapAt(index, index + 1) },
                    remove: { transforms.remove(at: index) }
                )
            }
            Menu {
                // .join is excluded: no field path in this milestone can produce the
                // list it collapses, so every field-mapping and cover-path
                // pipeline would hit its no-op branch — see ValueTransform.TransformKind.
                ForEach(TransformKind.allCases.filter { $0 != .join }, id: \.self) { kind in
                    Button(kindLabel(kind)) { transforms.append(defaultTransform(for: kind)) }
                }
            } label: {
                Label("Add Transform", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func kindLabel(_ kind: TransformKind) -> String {
        switch kind {
        case .trim: "Trim"
        case .collapseWhitespace: "Collapse Whitespace"
        case .replace: "Replace"
        case .regexReplace: "Regex Replace"
        case .regexExtract: "Regex Extract"
        case .split: "Split"
        case .join: "Join"
        case .slice: "Slice"
        case .padLeft: "Pad Left"
        case .integer: "Extract Integer"
        case .date: "Date"
        case .changeCase: "Change Case"
        case .decodeHTMLEntities: "Decode HTML Entities"
        case .removeBracketed: "Remove Bracketed"
        case .mapValues: "Map Values"
        case .resolveURL: "Resolve URL"
        case .percentDecode: "Percent Decode"
        }
    }

    private func defaultTransform(for kind: TransformKind) -> ValueTransform {
        switch kind {
        case .trim: .trim(characters: nil)
        case .collapseWhitespace: .collapseWhitespace
        case .replace: .replace(find: "", with: "")
        case .regexReplace: .regexReplace(pattern: "", with: "")
        case .regexExtract: .regexExtract(pattern: "", group: 0)
        case .split: .split(separator: "", index: 0)
        case .join: .join(separator: "")
        case .slice: .slice(offset: 0, count: nil)
        case .padLeft: .padLeft(width: 0, character: "0")
        case .integer: .integer
        case .date: .date(output: "yyyy-MM-dd")
        case .changeCase: .changeCase(.title)
        case .decodeHTMLEntities: .decodeHTMLEntities
        case .removeBracketed: .removeBracketed(kinds: [.round])
        case .mapValues: .mapValues(table: [:])
        case .resolveURL: .resolveURL(base: "")
        case .percentDecode: .percentDecode
        }
    }
}

private struct TransformChip: View {
    @Binding var transform: ValueTransform
    let isFirst: Bool
    let isLast: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    @State private var showingEditor = false

    var body: some View {
        HStack(spacing: 4) {
            Text(transform.label)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.secondary.opacity(0.15)))
            IconButton("Edit", systemImage: "pencil") { showingEditor = true }
                .popover(isPresented: $showingEditor) {
                    TransformParamsEditor(transform: $transform)
                        .padding(12)
                        .frame(width: 320)
                }
            IconButton("Move Up", systemImage: "chevron.up", action: moveUp)
                .disabled(isFirst)
            IconButton("Move Down", systemImage: "chevron.down", action: moveDown)
                .disabled(isLast)
            IconButton("Remove", systemImage: "xmark.circle", action: remove)
        }
    }
}

/// Parameter controls for one transform, switched on its case — the popover behind a
/// chip's edit button.
private struct TransformParamsEditor: View {
    @Binding var transform: ValueTransform

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch transform {
            case let .trim(characters):
                TextField("Characters (blank = whitespace)", text: Binding(
                    get: { characters ?? "" },
                    set: { transform = .trim(characters: $0.isEmpty ? nil : $0) }
                ))
                .textFieldStyle(.roundedBorder)

            case .collapseWhitespace, .integer, .decodeHTMLEntities, .percentDecode:
                Text("No parameters.").font(.caption).foregroundStyle(.secondary)

            case let .replace(find, with):
                TextField("Find", text: Binding(
                    get: { find }, set: { transform = .replace(find: $0, with: with) }
                )).textFieldStyle(.roundedBorder)
                TextField("Replace with", text: Binding(
                    get: { with }, set: { transform = .replace(find: find, with: $0) }
                )).textFieldStyle(.roundedBorder)

            case let .regexReplace(pattern, with):
                TextField("Pattern", text: Binding(
                    get: { pattern }, set: { transform = .regexReplace(pattern: $0, with: with) }
                )).textFieldStyle(.roundedBorder)
                TextField("Replace with", text: Binding(
                    get: { with }, set: { transform = .regexReplace(pattern: pattern, with: $0) }
                )).textFieldStyle(.roundedBorder)

            case let .regexExtract(pattern, group):
                TextField("Pattern", text: Binding(
                    get: { pattern },
                    set: { transform = .regexExtract(pattern: $0, group: group) }
                )).textFieldStyle(.roundedBorder)
                Stepper(
                    "Group \(group)",
                    value: Binding(
                        get: { group },
                        set: { transform = .regexExtract(pattern: pattern, group: $0) }
                    ), in: 0 ... 9
                )

            case let .split(separator, index):
                TextField("Separator", text: Binding(
                    get: { separator },
                    set: { transform = .split(separator: $0, index: index) }
                )).textFieldStyle(.roundedBorder)
                Stepper(
                    "Index \(index)",
                    value: Binding(
                        get: { index }, set: { transform = .split(separator: separator, index: $0) }
                    ), in: 0 ... 20
                )

            case let .join(separator):
                TextField("Separator", text: Binding(
                    get: { separator }, set: { transform = .join(separator: $0) }
                )).textFieldStyle(.roundedBorder)

            case let .slice(offset, count):
                Stepper(
                    "Offset \(offset)",
                    value: Binding(
                        get: { offset }, set: { transform = .slice(offset: $0, count: count) }
                    ), in: 0 ... 200
                )
                Toggle("Limit count", isOn: Binding(
                    get: { count != nil },
                    set: { transform = .slice(offset: offset, count: $0 ? (count ?? 1) : nil) }
                ))
                if let count {
                    Stepper(
                        "Count \(count)",
                        value: Binding(
                            get: { count }, set: { transform = .slice(offset: offset, count: $0) }
                        ), in: 0 ... 200
                    )
                }

            case let .padLeft(width, character):
                Stepper(
                    "Width \(width)",
                    value: Binding(
                        get: { width },
                        set: { transform = .padLeft(width: $0, character: character) }
                    ), in: 0 ... 20
                )
                TextField("Character", text: Binding(
                    get: { character },
                    set: { transform = .padLeft(width: width, character: String($0.prefix(1))) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)

            case let .date(output):
                TextField("Output format (e.g. yyyy-MM-dd)", text: Binding(
                    get: { output }, set: { transform = .date(output: $0) }
                )).textFieldStyle(.roundedBorder)

            case let .changeCase(letterCase):
                Picker("Case", selection: Binding(
                    get: { letterCase }, set: { transform = .changeCase($0) }
                )) {
                    ForEach(LetterCase.allCases) { Text($0.label).tag($0) }
                }

            case let .removeBracketed(kinds):
                ForEach(BracketKind.allCases, id: \.self) { kind in
                    Toggle(kind.rawValue.capitalized, isOn: Binding(
                        get: { kinds.contains(kind) },
                        set: { isOn in
                            var newKinds = kinds
                            if isOn {
                                if !newKinds.contains(kind) {
                                    newKinds.append(kind)
                                }
                            } else {
                                newKinds.removeAll { $0 == kind }
                            }
                            transform = .removeBracketed(kinds: newKinds)
                        }
                    ))
                }

            case let .mapValues(table):
                StringDictionaryRows(entries: Binding(
                    get: { table }, set: { transform = .mapValues(table: $0) }
                ), kind: "Mapping")

            case let .resolveURL(base):
                TextField("Base URL", text: Binding(
                    get: { base }, set: { transform = .resolveURL(base: $0) }
                )).textFieldStyle(.roundedBorder)
            }
        }
    }
}

private enum CoverMode: String, CaseIterable, Identifiable {
    case none, path, template
    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .none: "None"
        case .path: "From Response"
        case .template: "URL Template"
        }
    }
}

private struct CoverSection: View {
    @Binding var cover: CoverSpec?

    private var mode: CoverMode {
        switch cover {
        case nil: .none
        case .path: .path
        case .template: .template
        }
    }

    var body: some View {
        Section("Cover") {
            Picker("Source", selection: Binding(
                get: { mode },
                set: { newMode in
                    switch newMode {
                    case .none: cover = nil
                    case .path:
                        cover = .path(CoverPathSpec(path: placeholderValuePath, transforms: []))
                    case .template: cover = .template("https://")
                    }
                }
            )) {
                ForEach(CoverMode.allCases) { Text($0.label).tag($0) }
            }

            switch cover {
            case let .path(spec):
                ValuePathField(
                    prompt: "e.g. results[0].artworkUrl100",
                    path: Binding(
                        get: { spec.path },
                        set: { newPath in
                            guard let newPath else { return }
                            cover = .path(CoverPathSpec(path: newPath, transforms: spec.transforms))
                        }
                    ),
                    allowsEmpty: false
                )
                Text(
                    "A transform that changes the URL's scheme, host, or port makes the cover silently absent, not an error — the app refuses to fetch art from a rewritten host."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                TransformChipList(transforms: Binding(
                    get: { spec.transforms },
                    set: { cover = .path(CoverPathSpec(path: spec.path, transforms: $0)) }
                ))
            case let .template(template):
                TextField("URL template (e.g. https://.../{id}.jpg)", text: Binding(
                    get: { template }, set: { cover = .template($0) }
                )).textFieldStyle(.roundedBorder)
            case nil:
                EmptyView()
            }
        }
    }
}

/// Auth section: the request-shape fields live in `definition.auth`; the secret itself is
/// never part of it — it reads/writes the Keychain directly through `LibraryModel`'s
/// Task 7 API, keyed on `sourceID`. Mirrors `SettingsView`'s Discogs token block.
private struct AuthSection: View {
    @Bindable var model: LibraryModel
    @Binding var auth: AuthSpec?
    let sourceID: String
    let errors: [SourceDefinitionError]
    @State private var secretInput = ""
    @State private var secretMessage = ""
    @State private var secretIsSet = false

    private var formatErrors: [SourceDefinitionError] {
        errors.filter {
            if case .missingSecretPlaceholder = $0 {
                true
            } else {
                false
            }
        }
    }

    var body: some View {
        Section("Authentication") {
            Toggle("Requires authentication", isOn: Binding(
                get: { auth != nil },
                set: { isOn in
                    auth = isOn
                        ? (auth ?? AuthSpec(
                            placement: .header, name: "Authorization", format: "Bearer {secret}",
                            required: true
                        ))
                        : nil
                }
            ))

            if let spec = Binding($auth) {
                Picker("Placement", selection: spec.placement) {
                    Text("Header").tag(AuthSpec.Placement.header)
                    Text("Query").tag(AuthSpec.Placement.query)
                }
                TextField("Name (header or query key)", text: spec.name)
                    .textFieldStyle(.roundedBorder)
                TextField("Format, e.g. \"Bearer {secret}\"", text: spec.format)
                    .textFieldStyle(.roundedBorder)
                ForEach(formatErrors.indices, id: \.self) { errorText(formatErrors[$0]) }
                Toggle("Required to run", isOn: spec.required)

                Divider()
                // Never prefilled, and presence is checked without reading the secret, so
                // opening the editor can't ask for the Keychain password (#48).
                SecureField(
                    "Secret",
                    text: $secretInput,
                    prompt: Text(secretIsSet
                        ? "Saved. Paste a new secret to replace it."
                        : "Paste a secret")
                )
                .textFieldStyle(.roundedBorder)
                .task(id: sourceID) { secretIsSet = model.hasCustomToken(for: sourceID) }
                HStack {
                    Button("Save Secret") {
                        do {
                            try model.setCustomToken(
                                secretInput.trimmingCharacters(in: .whitespacesAndNewlines),
                                for: sourceID
                            )
                            secretInput = ""
                            secretIsSet = true
                            secretMessage = "Saved."
                        } catch {
                            secretMessage = "Couldn't save the secret."
                        }
                    }
                    .disabled(
                        sourceID.isEmpty
                            || secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    Button("Remove Secret") {
                        do {
                            try model.clearCustomToken(for: sourceID)
                            secretInput = ""
                            secretIsSet = false
                            secretMessage = "Removed."
                        } catch {
                            secretMessage = "Couldn't remove the secret from the Keychain. Try again."
                        }
                    }
                    .disabled(!secretIsSet)
                }
                Text(secretIsSet ? "Secret set" : "No secret set")
                    .font(.caption)
                if !secretMessage.isEmpty {
                    Text(secretMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
