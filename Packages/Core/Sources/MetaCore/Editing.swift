import Foundation

/// How a field reads across a multi-file selection (EDIT-02).
public enum FieldState: Equatable, Sendable {
    /// No selected file has a value for the field.
    case absent
    /// Every selected file shares the same value.
    case uniform(String)
    /// Selected files disagree — editing replaces all (or leaves them be).
    case mixed
}

public extension FieldState {
    /// The shared value when uniform, otherwise nil (absent or mixed).
    var uniformValue: String? {
        if case let .uniform(value) = self { return value }
        return nil
    }
}

public enum FieldAggregator {
    /// Collapses one field's values across `tracks` into a `FieldState`. Compares each
    /// track's whole list, shown joined by `MultiValue.separator`, so [A, B] and [A, C]
    /// read as mixed (#34).
    public static func state(forKey key: String, in tracks: [LoadedTrack]) -> FieldState {
        guard !tracks.isEmpty else { return .absent }
        let values = tracks.map { $0.display(key) }
        let first = values[0]
        guard values.allSatisfy({ $0 == first }) else { return .mixed }
        return first.isEmpty ? .absent : .uniform(first)
    }
}

/// A reversible record of one field's values across a set of files. Applying a
/// change yields the prior snapshot (undo); applying that yields the overwritten
/// snapshot (redo) — so undo/redo is just replaying snapshots.
public struct FieldSnapshot: Sendable, Equatable {
    public let key: String
    /// Values to set per file URL; an empty array means "remove the field".
    public let valuesByURL: [URL: [String]]
}

/// One field change requested by a caller: set `key` to `values` across `targets`.
/// Several of these can be applied as a single undo unit via `EditingState.setFields`.
public struct FieldChange: Sendable, Equatable {
    public let key: String
    public let values: [String]
    public let targets: Set<URL>

    public init(key: String, values: [String], targets: Set<URL>) {
        self.key = key
        self.values = values
        self.targets = targets
    }
}

/// A staged change to a file's cover art (ART-02/03). Held separately from text
/// tags because the payload is binary and not part of the undo history.
public enum CoverChange: Sendable, Equatable {
    case set(data: Data, mimeType: String)
    case remove
}

/// A dirty track plus its on-disk baseline (and any staged cover change), so a
/// writer can persist just what changed.
public struct PendingSave: Sendable, Equatable {
    public let track: LoadedTrack
    public let baseline: TrackTags
    public let coverChange: CoverChange?

    public init(track: LoadedTrack, baseline: TrackTags, coverChange: CoverChange? = nil) {
        self.track = track
        self.baseline = baseline
        self.coverChange = coverChange
    }

    /// The field edits this save holds, aimed at `url`: every field whose values differ
    /// from the baseline, an empty list for one removed. Used to put back edits made while
    /// a rename or restore ran, after the list reloads (#31).
    public func fieldChanges(to url: URL) -> [FieldChange] {
        let keys = Set(track.tags.fields.keys).union(baseline.fields.keys)
        return keys.sorted().compactMap { key in
            let values = track.tags.all(key)
            guard values != baseline.all(key) else { return nil }
            return FieldChange(key: key, values: values, targets: [url])
        }
    }
}

public enum TagEditor {
    /// Sets `key` to `values` on the target files within `tracks`. Returns the updated
    /// tracks and a snapshot of the prior values for undo.
    public static func apply(
        key: String,
        values: [String],
        targets: Set<URL>,
        tracks: [LoadedTrack]
    ) -> (tracks: [LoadedTrack], undo: FieldSnapshot) {
        let key = TagKey.normalized(key)
        var updated = tracks
        var prior: [URL: [String]] = [:]
        for index in updated.indices where targets.contains(updated[index].url) {
            prior[updated[index].url] = updated[index].tags.all(key)
            updated[index].tags.setValues(values, forKey: key)
        }
        return (updated, FieldSnapshot(key: key, valuesByURL: prior))
    }

    /// Restores the values in `snapshot`, returning the updated tracks and the inverse
    /// snapshot (what was overwritten) for the opposite direction.
    public static func restore(
        _ snapshot: FieldSnapshot,
        tracks: [LoadedTrack]
    ) -> (tracks: [LoadedTrack], inverse: FieldSnapshot) {
        var updated = tracks
        var inverse: [URL: [String]] = [:]
        let indexByURL = Dictionary(
            updated.enumerated().map { ($1.url, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (url, values) in snapshot.valuesByURL {
            guard let index = indexByURL[url] else { continue }
            inverse[url] = updated[index].tags.all(snapshot.key)
            updated[index].tags.setValues(values, forKey: snapshot.key)
        }
        return (updated, FieldSnapshot(key: snapshot.key, valuesByURL: inverse))
    }
}
