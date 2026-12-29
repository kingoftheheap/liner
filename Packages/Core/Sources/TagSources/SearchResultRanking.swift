import Foundation

public extension SourceSearchResult {
    /// Whether this result has exactly as many tracks as the files being tagged, which marks
    /// the edition that fits them (a deluxe or reissue edition usually has more).
    func matchesFileCount(_ fileCount: Int) -> Bool {
        fileCount > 0 && trackCount == fileCount
    }

    /// `results` with the ones that match `fileCount` first; each group keeps the source's order.
    static func matchingFileCountFirst(
        _ results: [SourceSearchResult], fileCount: Int
    ) -> [SourceSearchResult] {
        results.filter { $0.matchesFileCount(fileCount) } +
            results.filter { !$0.matchesFileCount(fileCount) }
    }
}
