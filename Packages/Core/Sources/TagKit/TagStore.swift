import Foundation
import MetaCore

/// Coordinates tag-engine I/O off the main thread (NFR-01). Reads are independent
/// per file and run concurrently; the UI receives only `Sendable` snapshots and
/// never touches a live `TagFile`. Write serialization will live here in M3.
public actor TagStore {
    public init() {}

    /// Loads many files concurrently with bounded parallelism, dropping any that
    /// fail to open. Order follows `urls` (failed entries are omitted).
    public func loadAll(urls: [URL], maxConcurrent: Int = 8) async -> [LoadedTrack] {
        guard !urls.isEmpty else { return [] }
        let limit = max(1, maxConcurrent)
        var results = [LoadedTrack?](repeating: nil, count: urls.count)

        await withTaskGroup(of: (Int, LoadedTrack?).self) { group in
            var next = 0
            func submit(_ index: Int) {
                let url = urls[index]
                group.addTask { (index, TagStore.read(url: url)) }
            }
            while next < min(limit, urls.count) {
                submit(next)
                next += 1
            }
            for await (index, track) in group {
                results[index] = track
                if next < urls.count {
                    submit(next)
                    next += 1
                }
            }
        }
        return results.compactMap(\.self)
    }

    /// Persists a track's edits: diffs its tags against the on-disk `baseline` and
    /// writes only the changed fields through the backup + atomic-write path (NFR-02).
    /// Stateless; safe to call concurrently across different files. No-op if nothing
    /// changed.
    public static func write(
        track: LoadedTrack,
        baseline: TrackTags,
        coverChange: CoverChange? = nil,
        backup: BackupStore? = BackupStore(),
        id3: ID3SaveOptions = ID3SaveOptions()
    ) throws {
        let changes = changedFields(from: baseline, to: track.tags)
        guard !changes.isEmpty || coverChange != nil else { return }
        try TagWriter.update(path: track.url.path, backup: backup, id3: id3) { file in
            for (key, values) in changes {
                file.setValues(values, forKey: key)
            }
            switch coverChange {
            case let .set(data, mimeType): file.setCover(data, mimeType: mimeType)
            case .remove: file.removeCover()
            case nil: break
            }
        }
    }

    /// Reads a file's embedded cover art (ART-01). Stateless; safe off the main
    /// thread. Returns nil when there is no picture or the file can't be opened.
    public static func readCover(url: URL) -> (data: Data, mimeType: String)? {
        TagFile.open(path: url.path)?.cover()
    }

    /// Keys whose values differ between `old` and `new`; the new value (empty array
    /// means the field was removed).
    private static func changedFields(from old: TrackTags,
                                      to new: TrackTags) -> [String: [String]]
    {
        var changes: [String: [String]] = [:]
        for key in Set(old.fields.keys).union(new.fields.keys) {
            let oldValues = old.fields[key] ?? []
            let newValues = new.fields[key] ?? []
            if oldValues != newValues { changes[key] = newValues }
        }
        return changes
    }

    /// Reads one file's tags into a snapshot. Stateless and safe to call
    /// concurrently (each call opens its own handle). Returns nil if unreadable.
    public static func read(url: URL) -> LoadedTrack? {
        guard let file = TagFile.open(path: url.path) else { return nil }
        var fields: [String: [String]] = [:]
        for key in file.allKeys() {
            let values = file.values(forKey: key)
            if !values.isEmpty { fields[key] = values }
        }
        return LoadedTrack(
            url: url,
            tags: TrackTags(fields: fields),
            durationMs: file.durationMs
        )
    }
}
