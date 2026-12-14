import Foundation

/// The editable working set for the file list: the current tracks, their on-disk
/// baseline (for dirty detection), and an undo/redo history (NFR-03). All mutation
/// goes through here so editing, dirty state, and undo stay consistent. Pure value
/// type — fully unit-testable without the UI or the tag engine.
public struct EditingState: Sendable, Equatable {
    public private(set) var tracks: [LoadedTrack]
    private var baseline: [URL: TrackTags]
    /// Each entry is one undoable action; a bulk action is a group of snapshots
    /// undone/redone together as a single step (#14).
    private var undoStack: [[FieldSnapshot]]
    private var redoStack: [[FieldSnapshot]]
    /// Staged cover-art edits per file (ART-02/03), applied on save. Not undoable.
    private var pendingCovers: [URL: CoverChange]

    public init(_ tracks: [LoadedTrack] = []) {
        self.tracks = tracks
        baseline = Dictionary(
            tracks.map { ($0.url, $0.tags) },
            uniquingKeysWith: { first, _ in first }
        )
        undoStack = []
        redoStack = []
        pendingCovers = [:]
        refreshDirty()
    }

    // MARK: Reading

    /// How `key` reads across the given selection (EDIT-02).
    public func fieldState(_ key: String, targets: Set<URL>) -> FieldState {
        FieldAggregator.state(forKey: key, in: tracks.filter { targets.contains($0.url) })
    }

    public var hasUnsavedChanges: Bool {
        tracks.contains(where: \.isDirty)
    }

    public var dirtyCount: Int {
        tracks.lazy.filter(\.isDirty).count
    }

    /// Dirty tracks paired with their on-disk baseline and any staged cover change.
    public func pendingSaves() -> [PendingSave] {
        tracks.compactMap { track in
            guard track.isDirty else { return nil }
            return PendingSave(
                track: track,
                baseline: baseline[track.url] ?? TrackTags(),
                coverChange: pendingCovers[track.url]
            )
        }
    }

    /// The staged cover change for `url`, if any (drives the inspector preview).
    public func pendingCover(for url: URL) -> CoverChange? {
        pendingCovers[url]
    }

    // MARK: Editing (EDIT-01 bulk, EDIT-06 clear)

    /// Sets `key` to `values` across `targets` (empty `values` clears the field).
    /// No-op when the change wouldn't alter any target (keeps the undo stack clean).
    public mutating func setField(_ key: String, values: [String], targets: Set<URL>) {
        setFields([FieldChange(key: key, values: values, targets: targets)])
    }

    /// Applies several field changes as a single undoable action (#14): a bulk quick
    /// action or numbering pass collapses to one undo step instead of one per file.
    /// A no-op overall (nothing actually changed) pushes nothing.
    public mutating func setFields(_ changes: [FieldChange]) {
        var working = tracks
        var group: [FieldSnapshot] = []
        for change in changes where !change.targets.isEmpty {
            let (updated, undo) = TagEditor.apply(
                key: change.key,
                values: change.values,
                targets: change.targets,
                tracks: working
            )
            working = updated
            group.append(undo)
        }
        guard working != tracks else { return }
        tracks = working
        undoStack.append(group)
        redoStack.removeAll()
        refreshDirty()
    }

    // MARK: Cover art (ART-02/03)

    /// Stages a cover change for every target file. Marks them dirty; applied on save.
    public mutating func setCover(_ change: CoverChange, targets: Set<URL>) {
        guard !targets.isEmpty else { return }
        for url in targets {
            pendingCovers[url] = change
        }
        refreshDirty()
    }

    // MARK: Undo / redo (NFR-03)

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var canRedo: Bool {
        !redoStack.isEmpty
    }

    public mutating func undo() {
        guard let group = undoStack.popLast() else { return }
        redoStack.append(restoreGroup(group))
        refreshDirty()
    }

    public mutating func redo() {
        guard let group = redoStack.popLast() else { return }
        undoStack.append(restoreGroup(group))
        refreshDirty()
    }

    /// Restores every snapshot in a group (in reverse of how it was applied, so
    /// overlapping keys revert correctly) and returns the inverse group. Re-applying
    /// the inverse group with the same reverse traversal replays the action.
    private mutating func restoreGroup(_ group: [FieldSnapshot]) -> [FieldSnapshot] {
        var inverse: [FieldSnapshot] = []
        for snapshot in group.reversed() {
            let (updated, step) = TagEditor.restore(snapshot, tracks: tracks)
            tracks = updated
            inverse.append(step)
        }
        return inverse
    }

    // MARK: Persistence bookkeeping

    /// Marks what was written as saved: each written snapshot's tags become that file's
    /// baseline, and its staged cover is cleared if it is still the one written. An edit
    /// made while the write ran differs from the snapshot, so it stays unsaved (#31).
    public mutating func markSaved(_ written: [PendingSave]) {
        for item in written {
            let url = item.track.url
            baseline[url] = item.track.tags
            if pendingCovers[url] == item.coverChange {
                pendingCovers[url] = nil
            }
        }
        refreshDirty()
    }

    /// Drops every unsaved change: each file's tags go back to its baseline, staged
    /// covers are cleared, and undo/redo history is emptied (#50 "Don't Save"). Row order
    /// is kept.
    public mutating func discardChanges() {
        for index in tracks.indices {
            if let saved = baseline[tracks[index].url] {
                tracks[index].tags = saved
            }
        }
        pendingCovers = [:]
        undoStack = []
        redoStack = []
        refreshDirty()
    }

    // MARK: Ordering (sorting reorders rows; baseline/history are keyed by URL)

    public mutating func sort(by areInIncreasingOrder: (LoadedTrack, LoadedTrack) -> Bool) {
        tracks.sort(by: areInIncreasingOrder)
    }

    private mutating func refreshDirty() {
        for index in tracks.indices {
            let url = tracks[index].url
            let tagsChanged = baseline[url] != tracks[index].tags
            tracks[index].isDirty = tagsChanged || pendingCovers[url] != nil
        }
    }
}
