import Foundation

/// Per-track edit computation for the quick actions (CPY/QA). Pure and portable: each
/// function reads a file's current `TrackTags` and returns the field edits to apply as
/// `(key, values)` pairs, preserving multi-valued fields (#10) and never clearing a
/// field on empty input (#11). Reused by the Quick Actions sheet and, later, action
/// groups (M6). Keys are uppercased property keys.
public enum QuickActionPlanner {
    public typealias FieldEdit = (key: String, values: [String])

    /// Copy (or move) every value of `source` into `dest`. Skips entirely when the
    /// source has no values, so an empty source never wipes the destination (#11).
    /// When `move` is true and the keys differ, also clears the source.
    public static func copyField(
        from source: String, to dest: String, move: Bool, tags: TrackTags
    ) -> [FieldEdit] {
        // Empty strings don't count as content: a present-but-empty source ([""]) must
        // not overwrite the destination (#11), and stray empties aren't copied.
        let values = tags.all(source).filter { !$0.isEmpty }
        guard !values.isEmpty else { return [] }
        var edits: [FieldEdit] = [(key: dest, values: values)]
        if move, TagKey.normalized(source) != TagKey.normalized(dest) {
            edits.append((key: source, values: []))
        }
        return edits
    }

    /// Set `dest` from a `%token%` pattern built from the file's other fields (CPY-02),
    /// e.g. `%artist% - %album%`. No edit when every token in the pattern is empty (#11).
    public static func formatField(
        pattern: String, into dest: String, tags: TrackTags
    ) -> [FieldEdit] {
        guard let value = RenamePattern(pattern).renderValue(tags: tags), !value.isEmpty
        else { return [] }
        return [(key: dest, values: [value])]
    }

    /// Apply case conversion to every value of `key`. No edit when the field is absent.
    public static func changeCase(
        _ key: String, to letterCase: LetterCase, tags: TrackTags
    ) -> [FieldEdit] {
        let values = tags.all(key)
        guard !values.isEmpty else { return [] }
        return [(key: key, values: values.map { TextTransform.changeCase($0, to: letterCase) })]
    }

    /// Apply find & replace to every value of `key`. No edit when the field is absent.
    public static func findReplace(
        key: String, find: String, replace: String, regex: Bool,
        caseInsensitive: Bool, groupReferences: Bool, wholeField: Bool = false, tags: TrackTags
    ) -> [FieldEdit] {
        findReplace(
            key: key,
            replacer: TextTransform.Replacer(
                find: find, replace: replace, regex: regex,
                caseInsensitive: caseInsensitive, groupReferences: groupReferences,
                wholeField: wholeField
            ),
            tags: tags
        )
    }

    /// Apply a pre-compiled `Replacer` to every value of `key` — lets a caller compile
    /// the regex once and reuse it across a whole selection (#18).
    public static func findReplace(
        key: String, replacer: TextTransform.Replacer, tags: TrackTags
    ) -> [FieldEdit] {
        let values = tags.all(key)
        guard !values.isEmpty else { return [] }
        return [(key: key, values: values.map { replacer.apply($0) })]
    }
}
