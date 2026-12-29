import Foundation
import MetaCore

/// After a search, looks up the first results' song lists so each result can say how many of
/// the open files it names: the edition that holds the files names all of them.
public enum EditionCheck {
    /// Results looked up after each search. MusicBrainz allows one lookup a second.
    public static let limit = 10

    /// Fetches the release of each of the first `limit` results, in order, and reports it with
    /// how many of `files` it names. Stops at the first failed lookup (a busy or offline
    /// source fails them all) and when the task is cancelled.
    public static func run(
        resultIDs: [String],
        source: any TagSource,
        files: [LoadedTrack],
        limit: Int = EditionCheck.limit,
        report: @escaping @MainActor @Sendable (String, SourceRelease, Int) -> Void
    ) async {
        for id in resultIDs.prefix(limit) {
            guard !Task.isCancelled,
                  let release = try? await source.release(id),
                  !Task.isCancelled else { return }
            let found = ReleaseMatcher.filesFoundByName(release: release, files: files)
            await report(id, release, found)
        }
    }
}
