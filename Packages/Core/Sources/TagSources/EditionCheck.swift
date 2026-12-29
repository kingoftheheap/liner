import Foundation
import MetaCore

/// How a release's song list fits the open files: how many files it names, and how many of
/// its tracks are none of them (a deluxe edition's extras).
public struct EditionFit: Equatable, Sendable {
    public let found: Int
    public let otherTracks: Int

    public init(found: Int, otherTracks: Int) {
        self.found = found
        self.otherTracks = otherTracks
    }

    /// The release names every file and has no other tracks: the edition that holds them.
    public func isExact(fileCount: Int) -> Bool {
        found == fileCount && otherTracks == 0
    }
}

/// After a search, looks up the first results' song lists so each result can say how many of
/// the open files it names: the edition that holds the files names all of them.
public enum EditionCheck {
    /// Results looked up after each search. MusicBrainz allows one lookup a second.
    public static let limit = 10

    /// Fetches the release of each of the first `limit` results, in order, and reports it with
    /// how it fits `files`. Stops at the first failed lookup (a busy or offline
    /// source fails them all) and when the task is cancelled.
    public static func run(
        resultIDs: [String],
        source: any TagSource,
        files: [LoadedTrack],
        limit: Int = EditionCheck.limit,
        report: @escaping @MainActor @Sendable (String, SourceRelease, EditionFit) -> Void
    ) async {
        for id in resultIDs.prefix(limit) {
            guard !Task.isCancelled,
                  let release = try? await source.release(id),
                  !Task.isCancelled else { return }
            await report(id, release, ReleaseMatcher.editionFit(release: release, files: files))
        }
    }
}
