import Foundation

/// Runs an `ActionGroup` against a file's tags (AG-03). Applies each action in order to
/// a working copy — so a later action sees the earlier one's result — then diffs against
/// the original to return only the fields that actually changed, as `(key, values)`
/// edits ready for `EditingState.setFields`. Pure and portable; reuses the M5 primitives.
public enum ActionGroupRunner {
    /// The outcome of running a group against one file: the net tag edits, plus the
    /// filename of a cover to import if the group had an `importCover` action (cover art
    /// isn't a tag field, so it rides alongside the edits).
    public struct Result: Sendable {
        public var edits: [QuickActionPlanner.FieldEdit]
        public var coverImportFilename: String?
    }

    /// Runs `group` on one file. To run one group over many files, `prepare` it once.
    public static func result(
        for group: ActionGroup, on original: TrackTags, url: URL
    ) -> Result {
        prepare(group).result(on: original, url: url)
    }

    /// Readies `group` for many files: each import-from-filename pattern is compiled
    /// once here, not once per file (#27).
    public static func prepare(_ group: ActionGroup) -> Prepared {
        let actions = group.actions.map(\.action)
        var masks: [Int: Prepared.Mask] = [:]
        for (index, action) in actions.enumerated() {
            if case let .importFromMask(pattern) = action {
                let importer = FilenameImportPattern(pattern)
                masks[index] = Prepared.Mask(importer: importer, compiled: importer.compiled())
            }
        }
        return Prepared(actions: actions, masks: masks)
    }

    /// A group ready to run on many files; see `prepare`.
    public struct Prepared: Sendable {
        struct Mask: Sendable {
            let importer: FilenameImportPattern
            let compiled: FilenameImportPattern.Compiled?
        }

        let actions: [Action]
        /// Compiled import-from-filename patterns, by action index.
        let masks: [Int: Mask]

        public func result(on original: TrackTags, url: URL) -> Result {
            var working = original
            var coverImport: String?
            for (index, action) in actions.enumerated() {
                if case let .importCover(filename) = action {
                    coverImport = filename // cover isn't a tag field; last one wins
                } else if let mask = masks[index] {
                    let text = mask.importer.text(for: url)
                    for (key, value) in mask.compiled?.parse(text) ?? [:] {
                        working.setValues([value], forKey: key)
                    }
                } else {
                    ActionGroupRunner.apply(action, to: &working, url: url)
                }
            }
            // Diff working vs original: emit an edit for every key whose values changed.
            let keys = Set(original.fields.keys).union(working.fields.keys)
            let edits: [QuickActionPlanner.FieldEdit] = keys.sorted().compactMap { key in
                let new = working.all(key)
                return new == original.all(key) ? nil : (key: key, values: new)
            }
            return Result(edits: edits, coverImportFilename: coverImport)
        }
    }

    private static func apply(_ action: Action, to tags: inout TrackTags, url _: URL) {
        switch action {
        case let .setValue(key, value):
            // A value with %tokens% is a pattern over the file's fields (AG-02); one where
            // every token is empty leaves the field alone (#11).
            if RenamePattern(value).hasToken {
                applyEdits(
                    QuickActionPlanner.formatField(pattern: value, into: key, tags: tags),
                    to: &tags
                )
            } else {
                tags.setValues(value.isEmpty ? [] : [value], forKey: key)
            }

        // Delegate to the shared QuickActionPlanner so a group action behaves identically
        // to the equivalent Quick Action — one source of truth for CPY/QA (incl. the #11
        // empty-source rule) rather than a divergent copy. [review 7]
        case let .changeCase(key, letterCase):
            applyEdits(QuickActionPlanner.changeCase(key, to: letterCase, tags: tags), to: &tags)

        case let .findReplace(
            key,
            find,
            replace,
            regex,
            caseInsensitive,
            groupReferences,
            wholeField
        ):
            applyEdits(
                QuickActionPlanner.findReplace(
                    key: key, find: find, replace: replace, regex: regex,
                    caseInsensitive: caseInsensitive, groupReferences: groupReferences,
                    wholeField: wholeField ?? false, tags: tags
                ),
                to: &tags
            )

        case let .copyField(from, to, move):
            applyEdits(
                QuickActionPlanner.copyField(from: from, to: to, move: move, tags: tags), to: &tags
            )

        case .importFromMask:
            break // handled by `Prepared.result` with the pattern compiled once (#27)

        case let .removeField(key):
            tags.setValues([], forKey: key)

        case let .mergeFields(sources, into, separator):
            let parts = sources.compactMap { tags.first($0) }.filter { !$0.isEmpty }
            guard !parts.isEmpty else { return }
            tags.setValues([parts.joined(separator: separator)], forKey: into)

        case let .splitField(key, separator, into):
            guard let value = tags.first(key), !value.isEmpty else { return }
            // Read the source before assigning, so `key` may also appear in `into`.
            let parts = value.components(separatedBy: separator)
            for (index, dest) in into.enumerated() where index < parts.count {
                let piece = parts[index].trimmingCharacters(in: .whitespaces)
                tags.setValues(piece.isEmpty ? [] : [piece], forKey: dest)
            }

        case .importCover:
            break // handled by `result` (not a tag edit)
        }
    }

    private static func applyEdits(
        _ edits: [QuickActionPlanner.FieldEdit], to tags: inout TrackTags
    ) {
        for edit in edits {
            tags.setValues(edit.values, forKey: edit.key)
        }
    }
}
