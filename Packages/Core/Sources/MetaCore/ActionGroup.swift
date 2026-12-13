import Foundation

/// One step in an action group (AG-02). Each case wraps a transform primitive that
/// already exists (case conversion, find/replace, copy/move, filename import) so
/// behavior stays consistent with the Quick Actions sheet. `Codable` so groups persist
/// as JSON (AG-04) and can be shared (AG-05). Keys are uppercase property keys.
public enum Action: Codable, Sendable, Equatable {
    /// Set `key` to a value (empty clears the field). `%token%`s in the value are filled
    /// from the file's fields (`%artist% - %album%`), which covers "format value".
    case setValue(key: String, value: String)
    /// Change the case of every value of `key`.
    case changeCase(key: String, letterCase: LetterCase)
    /// Find & replace across every value of `key` (literal or regex).
    case findReplace(
        key: String, find: String, replace: String,
        regex: Bool, caseInsensitive: Bool, groupReferences: Bool,
        wholeField: Bool? = nil
    )
    /// Copy (or move) every value of `from` into `to`; empty source is a no-op.
    case copyField(from: String, to: String, move: Bool)
    /// Parse tag values out of the filename with a `%token%` mask.
    case importFromMask(pattern: String)
    /// Remove `key` entirely.
    case removeField(key: String)
    /// Join the first value of each `sources` key with `separator` into `into`.
    case mergeFields(sources: [String], into: String, separator: String)
    /// Split the first value of `key` by `separator`, assigning parts to `into` in order.
    case splitField(key: String, separator: String, into: [String])
    /// Import cover art from a file next to each track (e.g. "cover.jpg"). The runner
    /// reports the filename; the app reads the image and stages it as the cover.
    case importCover(filename: String)
}

/// An `Action` with a stable identity, so the editor's rows keep their identity while
/// their parameters are edited or the list is reordered (a plain `[Action]` keyed by
/// index or value would drop TextField focus on edit and risk stale-index access).
public struct GroupAction: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var action: Action

    public init(id: UUID = UUID(), _ action: Action) {
        self.id = id
        self.action = action
    }
}

/// A named, ordered, reusable sequence of actions (AG-01). Persisted between launches
/// (AG-04) as JSON.
public struct ActionGroup: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var actions: [GroupAction]

    public init(id: UUID = UUID(), name: String, actions: [GroupAction] = []) {
        self.id = id
        self.name = name
        self.actions = actions
    }

    /// Convenience: build a group from bare actions (wraps each with a fresh identity).
    public init(id: UUID = UUID(), name: String, actions: [Action]) {
        self.init(id: id, name: name, actions: actions.map { GroupAction($0) })
    }
}
