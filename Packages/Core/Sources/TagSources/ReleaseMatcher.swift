import Foundation
import MetaCore

/// One file paired with the source track it was matched to (SRC-05).
public struct MatchPair: Sendable, Equatable {
    public let fileURL: URL
    public let track: SourceTrack
    public let confidence: Double
    /// Whether the file's duration fits the chapter's (duration path only;
    /// nil when the pair came from track numbers or list order).
    public let fits: Bool?
    /// Matched by length alone while another file or chapter is almost as close.
    public var isAmbiguous = false
}

/// How a `MatchPlan` was produced.
public enum MatchMode: Sendable, Equatable {
    /// Paired by unique track number, else by list order.
    case byTagsOrOrder
    /// Paired by aligning file durations with chapter durations.
    case byDuration
    /// Each file holds a run of consecutive chapters, found by duration.
    case byChapterGroups
    /// Each file paired with the chapter of its own length, whatever the files' order, because
    /// neither tags nor names give one.
    case byLength
    /// No per-file chapter pairs; only book-level tags apply.
    case bookLevelOnly(BookLevelReason)
}

/// Why a plan offers only book-level tags.
public enum BookLevelReason: Sendable, Equatable {
    /// The audiobook release lists no chapters.
    case noChapters
    /// Fewer than half of the files fit a chapter (split chapters, unaligned files, or a single whole-book file).
    case chaptersDoNotFit
}

/// The result of matching a release's track listing against a set of loaded files.
public struct MatchPlan: Sendable, Equatable {
    public let pairs: [MatchPair]
    public let unmatchedFiles: [URL]
    public let unmatchedTracks: [SourceTrack]
    public let mode: MatchMode
    /// The files in the order the matcher considered them (used for track
    /// numbering when there are no chapter pairs).
    public let orderedFiles: [URL]
}

/// Aligns a `SourceRelease`'s tracks with a set of on-disk files (SRC-05).
///
/// An audiobook with no chapters yields a book-level-only plan. For an
/// audiobook where every track and every file has a duration, files are
/// aligned to chapters by duration (see `durationPlan`). Otherwise the preferred alignment is by
/// track number: if every file carries a parseable `TagKey.track` value,
/// each source track is paired with the file whose track number equals the
/// track's `position`; failing that, files and tracks are paired by list
/// order. Counts that don't line up leave the overlap paired and the
/// remainder reported as unmatched — pairs are never fabricated.
public enum ReleaseMatcher {
    /// Duration tolerance floor for the fit test, in milliseconds.
    static let fitToleranceMs = 6000.0
    /// Duration tolerance as a fraction of the chapter length.
    static let fitToleranceFraction = 0.02
    /// Alignment cost of leaving a file or chapter unpaired. Above 0.5 so a
    /// merged file (two chapters in one) strictly prefers pairing with one of
    /// its chapters over being skipped alongside both: pair(1.0) + skip <
    /// 3 × skip. At exactly 0.5 the two cost the same and only
    /// the order in which the forward reconstruction tries options decides.
    static let skipPenalty = 0.6
    /// Alignment cost added per extra chapter in a merged run (#39). Small next
    /// to `skipPenalty`, so a run that fits beats one chapter plus unpaired
    /// ones, but on otherwise equal cost the shorter run wins.
    static let mergedChapterPenalty = 0.05
    /// The largest gap (files × chapters) the merged-run search covers. Its cost
    /// grows with files × chapters × run length, so a huge, badly aligned book
    /// (e.g. 400 files that fit nothing) keeps its one-to-one pairs there instead
    /// of taking seconds. A 100 × 100 gap takes about 0.3 s in a debug build.
    static let maxRunSearchGapCells = 10000
    /// Matching by length alone: another file or chapter this much further off (or less) could
    /// be the right one.
    static let ambiguousMarginMs = 2000

    public static func plan(release: SourceRelease, files: [LoadedTrack]) -> MatchPlan {
        plan(release: release, files: files, allowMergedRuns: true)
    }

    /// `allowMergedRuns: false` gives the plain one-to-one duration alignment
    /// (the behaviour before #39); tests compare the two.
    static func plan(
        release: SourceRelease,
        files: [LoadedTrack],
        allowMergedRuns: Bool
    ) -> MatchPlan {
        if release.isAudiobook, release.tracks.isEmpty {
            return MatchPlan(
                pairs: [],
                unmatchedFiles: [],
                unmatchedTracks: [],
                mode: .bookLevelOnly(.noChapters),
                orderedFiles: durationOrder(files).map(\.url)
            )
        }
        // Audiobooks only: a music source that later fills `durationMs` must
        // not silently switch away from tag/order matching.
        let usesDurations = release.isAudiobook &&
            !release.tracks.isEmpty && !files.isEmpty &&
            release.tracks.allSatisfy { $0.durationMs != nil } &&
            files.allSatisfy { $0.durationMs != nil }
        if usesDurations {
            return durationPlan(release: release, files: files, allowMergedRuns: allowMergedRuns)
        }
        return tagOrOrderPlan(release: release, files: files)
    }

    /// Today's matcher: unique track number, else list order.
    private static func tagOrOrderPlan(release: SourceRelease, files: [LoadedTrack]) -> MatchPlan {
        // Disc and Track together, so both discs of a set can be open at once (#92).
        let keys = files.compactMap { file in
            trackNumber(of: file).map { DiscTrack(disc: discNumber(of: file), track: $0) }
        }
        let byNumber = keys.count == files.count && Set(keys).count == files.count

        var pairs: [MatchPair] = []
        var unmatchedFiles: [URL] = []
        var unmatchedTracks: [SourceTrack] = []
        // Audiobooks list files in the same order the duration path uses, so Title
        // (list position) and Track (filename number) describe the same chapter.
        let listFiles = release.isAudiobook ? durationOrder(files) : files
        var orderedFiles = listFiles.map(\.url)

        if byNumber {
            // MusicBrainz gives each medium of a multi-disc release its own
            // 1-based positions, so `position` alone can collide across
            // discs (disc1 pos1, disc2 pos1, …). Among the tracks with the
            // file's number, the one on the file's Disc tag wins (#92), then
            // the closest title to the file's current title, then the lower
            // disc, so a file never pairs with more than one source track and
            // vice versa.
            let filesInOrder = files.sorted {
                (discNumber(of: $0), trackNumber(of: $0) ?? 0)
                    < (discNumber(of: $1), trackNumber(of: $1) ?? 0)
            }
            orderedFiles = filesInOrder.map(\.url)
            var usedTrackIndices: Set<Int> = []
            for file in filesInOrder {
                guard let number = trackNumber(of: file) else { continue }
                let fileTitle = file.tags.first(TagKey.title) ?? ""
                let fileDisc = leadingNumber(file.tags.first(TagKey.disc))
                func rank(_ track: SourceTrack) -> (Int, Double, Int) {
                    (track.discNumber == fileDisc ? 1 : 0,
                     similarity(fileTitle, track.title), -track.discNumber)
                }
                let bestIndex = release.tracks.indices
                    .filter {
                        release.tracks[$0].position == number && !usedTrackIndices.contains($0)
                    }
                    .max { rank(release.tracks[$0]) < rank(release.tracks[$1]) }
                if let bestIndex {
                    usedTrackIndices.insert(bestIndex)
                    pairs.append(makePair(file: file, track: release.tracks[bestIndex]))
                } else {
                    unmatchedFiles.append(file.url)
                }
            }
            for (index, sourceTrack) in release.tracks.enumerated()
                where !usedTrackIndices.contains(index)
            {
                unmatchedTracks.append(sourceTrack)
            }
        } else {
            // Music only: an audiobook's Track numbers come from list position, so its
            // titles must keep list order too.
            let sortedTracks = release.tracks.sorted(by: discThenPosition)
            let byName = release.isAudiobook ? [:] : nameMatches(listFiles, sortedTracks)
            for (file, track) in byName {
                pairs.append(makePair(file: listFiles[file], track: sortedTracks[track]))
            }
            // Files whose names match no track take the tracks left over, in list order.
            let usedTracks = Set(byName.values)
            let leftFiles = listFiles.indices.filter { byName[$0] == nil }
            let leftTracks = sortedTracks.indices.filter { !usedTracks.contains($0) }
            let count = min(leftFiles.count, leftTracks.count)
            for index in 0 ..< count {
                pairs.append(makePair(file: listFiles[leftFiles[index]],
                                      track: sortedTracks[leftTracks[index]]))
            }
            unmatchedFiles = leftFiles.dropFirst(count).map { listFiles[$0].url }
            unmatchedTracks = leftTracks.dropFirst(count).map { sortedTracks[$0] }
            if !byName.isEmpty {
                orderedFiles = pairs.sorted { discThenPosition($0.track, $1.track) }
                    .map(\.fileURL) + unmatchedFiles
            }
        }

        pairs.sort { discThenPosition($0.track, $1.track) }
        return MatchPlan(
            pairs: pairs,
            unmatchedFiles: unmatchedFiles,
            unmatchedTracks: unmatchedTracks,
            mode: .byTagsOrOrder,
            orderedFiles: orderedFiles
        )
    }

    // MARK: - Duration path

    /// Aligns files to chapters by duration through `align`, for any counts
    /// (equal counts too, so a missing chapter plus an extra file doesn't
    /// shift every pair between them). Each pair's `fits` comes from the
    /// fit test. Pairs that fit are then kept, and in each gap between them a
    /// file holding several consecutive chapters may pair with that run and be
    /// titled "First – Last" (#39, see `withMergedRuns`). If fewer than half
    /// the files fit a single chapter, the chapters may instead be
    /// long parts holding several consecutive chapters each, in which case each
    /// file is titled from its chapter group (`byChapterGroups`); otherwise the
    /// chapters don't describe these files and the plan is book-level only.
    /// When nothing gives the files' order, they may be matched by length alone (`lengthPlan`).
    private static func durationPlan(
        release: SourceRelease,
        files: [LoadedTrack],
        allowMergedRuns: Bool
    ) -> MatchPlan {
        let ordered = durationOrder(files)
        let chapters = release.tracks.sorted {
            ($0.discNumber, $0.position) < ($1.discNumber, $1.position)
        }
        let trim = release.durationTrim
        let expected = chapters.enumerated().map { index, chapter in
            var ms = chapter.durationMs ?? 0
            if index == 0 { ms -= trim?.introMs ?? 0 }
            if index == chapters.count - 1 { ms -= trim?.outroMs ?? 0 }
            return ms
        }
        let fileMs = ordered.map { $0.durationMs ?? 0 }
        let chapterMs = chapters.map { $0.durationMs ?? 0 }

        let lengths = Lengths(fileMs: fileMs, expectedMs: expected, chapterMs: chapterMs)

        let oneToOne = align(lengths, files: 0 ..< fileMs.count, chapters: 0 ..< expected.count,
                             allowRuns: false)
        let fitted = oneToOne.map { lengths.fits($0.file, $0.chapters) }
        // The one-to-one test counts only the one-to-one pairs, as before #39, so
        // a folder of long parts still goes to the chapter-group partition below.
        let alignsInOrder = fitted.filter(\.self).count * 2 >= files.count
        // Runs are searched only for a folder that passed the one-to-one test.
        let pairing = allowMergedRuns && alignsInOrder
            ? withMergedRuns(oneToOne, fitted: fitted, lengths: lengths)
            : oneToOne

        if trackKeys(ordered) == nil, !FilenameHints.namesMostlyCountUp(ordered.map(\.url)),
           let plan = lengthPlan(ordered, chapters: chapters, lengths: lengths, inOrder: pairing)
        {
            return plan
        }

        let orderedFiles = ordered.map(\.url)
        if !alignsInOrder {
            if files.count >= 2, files.count < chapters.count,
               let groups = groupChapters(fileMs: fileMs, expectedMs: expected)
            {
                let groupPairs = groups.enumerated().map { fileIndex, range in
                    let title = groupTitle(chapters[range])
                    let total = chapters[range].reduce(0) { $0 + ($1.durationMs ?? 0) }
                    return MatchPair(
                        fileURL: ordered[fileIndex].url,
                        track: SourceTrack(
                            position: fileIndex + 1,
                            title: title,
                            artist: nil,
                            discNumber: 1,
                            durationMs: total
                        ),
                        confidence: 1.0,
                        fits: true
                    )
                }
                return MatchPlan(
                    pairs: groupPairs,
                    unmatchedFiles: [],
                    unmatchedTracks: [],
                    mode: .byChapterGroups,
                    orderedFiles: orderedFiles
                )
            }
            return MatchPlan(
                pairs: [],
                unmatchedFiles: [],
                unmatchedTracks: [],
                mode: .bookLevelOnly(.chaptersDoNotFit),
                orderedFiles: orderedFiles
            )
        }
        var pairs: [MatchPair] = []
        for (fileIndex, run) in pairing {
            if run.count == 1 {
                let chapterIndex = run.lowerBound
                let fits = lengths.fits(fileIndex, run)
                pairs.append(MatchPair(
                    fileURL: ordered[fileIndex].url,
                    track: chapters[chapterIndex],
                    confidence: fits ? 1.0 : 0.3,
                    fits: fits
                ))
            } else {
                // `align` only builds runs that fit.
                let first = chapters[run.lowerBound]
                pairs.append(MatchPair(
                    fileURL: ordered[fileIndex].url,
                    track: SourceTrack(
                        position: first.position,
                        title: groupTitle(chapters[run]),
                        artist: nil,
                        discNumber: first.discNumber,
                        durationMs: chapterMs[run].reduce(0, +)
                    ),
                    confidence: 1.0,
                    fits: true
                ))
            }
        }

        let pairedFiles = Set(pairing.map(\.file))
        let pairedChapters = Set(pairing.flatMap(\.chapters))
        let unmatchedFiles = ordered.indices
            .filter { !pairedFiles.contains($0) }
            .map { ordered[$0].url }
        let unmatchedTracks = chapters.indices
            .filter { !pairedChapters.contains($0) }
            .map { chapters[$0] }
        return MatchPlan(
            pairs: pairs,
            unmatchedFiles: unmatchedFiles,
            unmatchedTracks: unmatchedTracks,
            mode: .byDuration,
            orderedFiles: orderedFiles
        )
    }

    /// Pairs each file with the chapter of its own length, closest pairs first, whatever the
    /// files' order. With no order to back a pair up, it must be within 10% of the chapter
    /// (at least 1 s, at most `fitToleranceMs`), and is marked ambiguous when another file or
    /// chapter is within `ambiguousMarginMs` of being as close. Nil unless more than half the
    /// files pair, or when `inOrder` (the alignment in name order) explains more files or is
    /// the same.
    private static func lengthPlan(
        _ files: [LoadedTrack],
        chapters: [SourceTrack],
        lengths: Lengths,
        inOrder: [(file: Int, chapters: Range<Int>)]
    ) -> MatchPlan? {
        func error(_ file: Int, _ chapter: Int) -> Int {
            lengths.error(file, chapter ..< chapter + 1)
        }
        func isClose(_ file: Int, _ run: Range<Int>) -> Bool {
            let allowed = min(fitToleranceMs, max(1000, Double(lengths.expected(run)) * 0.1))
            return Double(lengths.error(file, run)) <= allowed
        }
        var candidates: [(error: Int, file: Int, chapter: Int)] = []
        for file in files.indices {
            for chapter in chapters.indices where isClose(file, chapter ..< chapter + 1) {
                candidates.append((error(file, chapter), file, chapter))
            }
        }
        var chapterOfFile: [Int: Int] = [:], fileOfChapter: [Int: Int] = [:]
        for pair in candidates.sorted(by: { $0 < $1 })
            where chapterOfFile[pair.file] == nil && fileOfChapter[pair.chapter] == nil
        {
            chapterOfFile[pair.file] = pair.chapter
            fileOfChapter[pair.chapter] = pair.file
        }
        func isAmbiguous(_ file: Int, _ chapter: Int) -> Bool {
            let limit = error(file, chapter) + ambiguousMarginMs
            return chapters.indices.contains { $0 != chapter && error(file, $0) <= limit }
                || files.indices.contains { $0 != file && error($0, chapter) <= limit }
        }

        let pairs = fileOfChapter.sorted { $0.key < $1.key }.map { chapter, file in
            let ambiguous = isAmbiguous(file, chapter)
            return MatchPair(fileURL: files[file].url, track: chapters[chapter],
                             confidence: ambiguous ? 0.5 : 1.0, fits: true, isAmbiguous: ambiguous)
        }
        let closeInOrder = inOrder.filter { isClose($0.file, $0.chapters) }
        guard pairs.count * 2 > files.count, pairs.count >= closeInOrder.count else { return nil }
        let isSameAsInOrder = closeInOrder.count == pairs.count && closeInOrder.allSatisfy {
            $0.chapters == $0.chapters.lowerBound ..< $0.chapters.lowerBound + 1
                && chapterOfFile[$0.file] == $0.chapters.lowerBound
        }
        if isSameAsInOrder, !pairs.contains(where: \.isAmbiguous) { return nil }

        let unmatchedFiles = files.indices.filter { chapterOfFile[$0] == nil }.map { files[$0].url }
        return MatchPlan(
            pairs: pairs,
            unmatchedFiles: unmatchedFiles,
            unmatchedTracks: chapters.indices.filter { fileOfChapter[$0] == nil }
                .map { chapters[$0] },
            mode: .byLength,
            orderedFiles: pairs.map(\.fileURL) + unmatchedFiles
        )
    }

    /// Order-preserving alignment of files to chapters (edit-distance DP).
    ///
    /// Cost model: pairing file i with chapter j costs the relative duration
    /// error `min(1, |file − expected| / max(expected, 1000))`, so a perfect
    /// fit is 0 and anything off by 100% or more is 1. Leaving a file or a
    /// chapter unpaired costs `skipPenalty`.
    ///
    /// Works on `files` × `chapters` (index ranges into `lengths`) and returns
    /// absolute indices. With `allowRuns`, a file may also pair with a run of
    /// 2 or more consecutive chapters (a merged file, #39), priced as the
    /// relative error against the run's summed length plus
    /// `mergedChapterPenalty` per extra chapter; a run is offered only when
    /// `Lengths.runExplainsFile` accepts it.
    ///
    /// The cheapest path wins; ties prefer a one-chapter pair, then shorter
    /// runs, then skipping a chapter, then skipping a file, decided from the
    /// start of the book, so on equal cost file k pairs with chapter k and the
    /// skips land at the end.
    private static func align(
        _ lengths: Lengths,
        files: Range<Int>,
        chapters: Range<Int>,
        allowRuns: Bool
    ) -> [(file: Int, chapters: Range<Int>)] {
        let n = files.count
        let m = chapters.count
        let firstFile = files.lowerBound
        let firstChapter = chapters.lowerBound
        let longestRun = allowRuns ? m : 1
        // The cost of pairing local file i with local chapters j..<j+k, or nil
        // when that run isn't allowed.
        func pairing(_ i: Int, _ j: Int, _ k: Int) -> Double? {
            let file = firstFile + i
            let run = firstChapter + j ..< firstChapter + j + k
            if k == 1 {
                return pairCost(lengths.fileMs[file], lengths.expectedMs[run.lowerBound])
            }
            guard lengths.runExplainsFile(file, run) else { return nil }
            return pairCost(lengths.fileMs[file], lengths.expected(run)) +
                mergedChapterPenalty * Double(k - 1)
        }
        // Speed only: once a run is too long to fit, every longer one is too.
        func runTooLong(_ i: Int, _ j: Int, _ k: Int) -> Bool {
            k >= 2 && lengths.overshoots(firstFile + i, firstChapter + j ..< firstChapter + j + k)
        }

        // cost[i][j]: cheapest alignment of files i..<n with chapters j..<m.
        var cost = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n, through: 0, by: -1) {
            for j in stride(from: m, through: 0, by: -1) {
                if i == n, j == m { continue }
                var best = Double.infinity
                if i < n, j < m {
                    for k in 1 ... min(longestRun, m - j) {
                        if runTooLong(i, j, k) { break }
                        if let step = pairing(i, j, k) {
                            best = min(best, cost[i + 1][j + k] + step)
                        }
                    }
                }
                if j < m { best = min(best, cost[i][j + 1] + skipPenalty) }
                if i < n { best = min(best, cost[i + 1][j] + skipPenalty) }
                cost[i][j] = best
            }
        }

        var pairs: [(file: Int, chapters: Range<Int>)] = []
        var i = 0
        var j = 0
        reconstruct: while i < n || j < m {
            if i < n, j < m {
                for k in 1 ... min(longestRun, m - j) {
                    if runTooLong(i, j, k) { break }
                    if let step = pairing(i, j, k), cost[i][j] == cost[i + 1][j + k] + step {
                        pairs.append((firstFile + i, firstChapter + j ..< firstChapter + j + k))
                        i += 1
                        j += k
                        continue reconstruct
                    }
                }
            }
            if j < m, cost[i][j] == cost[i][j + 1] + skipPenalty {
                j += 1
            } else {
                i += 1
            }
        }
        return pairs
    }

    /// Adds merged-file runs (#39) without disturbing any pair that fits.
    ///
    /// Every one-to-one pair that fits is kept. Each gap between kept pairs
    /// (the files and chapters strictly between them) is aligned again with
    /// runs allowed. The gap's run-aware alignment replaces its one-to-one
    /// pairs only when it uses at least one run; otherwise the gap is left
    /// exactly as the one-to-one alignment had it. So a file that fits its own
    /// chapter is never pushed out by a run, and a run never reaches past a
    /// kept pair.
    private static func withMergedRuns(
        _ oneToOne: [(file: Int, chapters: Range<Int>)],
        fitted: [Bool],
        lengths: Lengths
    ) -> [(file: Int, chapters: Range<Int>)] {
        var result: [(file: Int, chapters: Range<Int>)] = []
        var gapPairs: [(file: Int, chapters: Range<Int>)] = []
        var fileStart = 0
        var chapterStart = 0
        func closeGap(fileEnd: Int, chapterEnd: Int) {
            let files = fileStart ..< fileEnd
            let chapters = chapterStart ..< chapterEnd
            if !files.isEmpty, chapters.count >= 2,
               files.count * chapters.count <= maxRunSearchGapCells
            {
                let gap = align(lengths, files: files, chapters: chapters, allowRuns: true)
                if gap.contains(where: { $0.chapters.count > 1 }) {
                    result += gap
                    return
                }
            }
            result += gapPairs
        }
        for (pair, fits) in zip(oneToOne, fitted) {
            guard fits else {
                gapPairs.append(pair)
                continue
            }
            closeGap(fileEnd: pair.file, chapterEnd: pair.chapters.lowerBound)
            result.append(pair)
            fileStart = pair.file + 1
            chapterStart = pair.chapters.upperBound
            gapPairs = []
        }
        closeGap(fileEnd: lengths.fileMs.count, chapterEnd: lengths.expectedMs.count)
        return result
    }

    /// File and chapter lengths for the duration path, with prefix sums so a
    /// run's summed length is O(1).
    private struct Lengths {
        let fileMs: [Int]
        /// Chapter lengths with the first/last chapter trim applied.
        let expectedMs: [Int]
        /// Untrimmed chapter lengths (the base for the 2% tolerance).
        let chapterMs: [Int]
        private let expectedPrefix: [Int]
        /// Margin for `overshoots`: the last chapter's trim plus 1 s.
        private let overshootSlackMs: Double

        init(fileMs: [Int], expectedMs: [Int], chapterMs: [Int]) {
            self.fileMs = fileMs
            self.expectedMs = expectedMs
            self.chapterMs = chapterMs
            var expectedPrefix = [0]
            for index in expectedMs.indices {
                expectedPrefix.append(expectedPrefix[index] + expectedMs[index])
            }
            self.expectedPrefix = expectedPrefix
            let outroTrim = (chapterMs.last ?? 0) - (expectedMs.last ?? 0)
            overshootSlackMs = 1000 + Double(max(0, outroTrim))
        }

        /// Summed expected (trimmed) length of the chapters in `run`.
        func expected(_ run: Range<Int>) -> Int {
            expectedPrefix[run.upperBound] - expectedPrefix[run.lowerBound]
        }

        func error(_ file: Int, _ run: Range<Int>) -> Int {
            abs(fileMs[file] - expected(run))
        }

        /// The longest untrimmed chapter in a non-empty `run`.
        func longestChapter(_ run: Range<Int>) -> Int {
            chapterMs[run].max() ?? 0
        }

        /// `max(fitToleranceMs, longest untrimmed chapter × fitToleranceFraction)`.
        /// For one chapter this is the one-to-one tolerance. For a run it is
        /// based on the longest chapter, not the sum: a merged file differs
        /// from its chapters only at its two outer edges, so its real error
        /// does not grow with the number of chapters, while 2% of the sum
        /// would let a shifted window of a long run "fit" (#39 re-review).
        func tolerance(_ run: Range<Int>) -> Double {
            max(fitToleranceMs, Double(longestChapter(run)) * fitToleranceFraction)
        }

        /// The fit test shared by every duration pair.
        func fits(_ file: Int, _ run: Range<Int>) -> Bool {
            Double(error(file, run)) <= tolerance(run)
        }

        /// Whether `run` is already longer than the file by more than its
        /// tolerance plus `overshootSlackMs`. Adding a chapter grows the run's
        /// length by that chapter's (trimmed) length but its tolerance by at
        /// most 2% of that chapter's untrimmed length, so the overshoot can only shrink
        /// when the added chapter is the book's last, and then by at most its
        /// trim. Past this point no longer run starting here can fit.
        func overshoots(_ file: Int, _ run: Range<Int>) -> Bool {
            Double(expected(run) - fileMs[file]) > tolerance(run) + overshootSlackMs
        }

        /// Whether a run of 2+ chapters may explain the file: its total fits,
        /// and neither end chapter can be left out. An end chapter is left out
        /// (the run is rejected in favour of the shorter one) when the shorter
        /// run also fits and its error is at most `fitToleranceMs` (6 s) worse.
        /// That drops a chapter of 6 s or less, which lengths can't place, but
        /// keeps a real 90 s or 4 min end chapter whose absence leaves a 90 s or
        /// 4 min error.
        func runExplainsFile(_ file: Int, _ run: Range<Int>) -> Bool {
            guard fits(file, run) else { return false }
            let worstAllowed = Double(error(file, run)) + fitToleranceMs
            func canDrop(_ shorter: Range<Int>) -> Bool {
                fits(file, shorter) && Double(error(file, shorter)) <= worstAllowed
            }
            return !canDrop(run.lowerBound + 1 ..< run.upperBound) &&
                !canDrop(run.lowerBound ..< run.upperBound - 1)
        }
    }

    /// "First – Last" from the first and last non-blank chapter titles in the
    /// group; one title alone when they are the same chapter or equal; "" when
    /// no chapter has a title.
    private static func groupTitle(_ group: ArraySlice<SourceTrack>) -> String {
        let titles = group
            .map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = titles.first, let last = titles.last else { return "" }
        return first == last ? first : "\(first) – \(last)"
    }

    /// Splits the chapters into one consecutive, non-empty run per file so the
    /// total `|file − run length|` is smallest (DP over file × chapter boundary;
    /// prefix sums give run lengths). On equal cost the earlier boundary wins.
    /// Returns nil unless every file passes the fit test against its run.
    private static func groupChapters(fileMs: [Int], expectedMs: [Int]) -> [Range<Int>]? {
        let n = fileMs.count
        let m = expectedMs.count
        guard n >= 1, n <= m else { return nil }
        var prefix = [0]
        for ms in expectedMs {
            prefix.append(prefix[prefix.count - 1] + ms)
        }
        // best[i][j]: least total error for the first i files covering the first j chapters.
        var best = [[Int?]](repeating: [Int?](repeating: nil, count: m + 1), count: n + 1)
        var split = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        best[0][0] = 0
        for i in 1 ... n {
            for j in i ... m {
                for k in (i - 1) ..< j {
                    guard let before = best[i - 1][k] else { continue }
                    let cost = before + abs(fileMs[i - 1] - (prefix[j] - prefix[k]))
                    if let current = best[i][j], current <= cost { continue }
                    best[i][j] = cost
                    split[i][j] = k
                }
            }
        }
        guard best[n][m] != nil else { return nil }
        var ranges: [Range<Int>] = []
        var end = m
        for i in stride(from: n, through: 1, by: -1) {
            let start = split[i][end]
            ranges.append(start ..< end)
            end = start
        }
        ranges.reverse()
        for (index, range) in ranges.enumerated() {
            let groupMs = prefix[range.upperBound] - prefix[range.lowerBound]
            let tolerance = max(fitToleranceMs, Double(fileMs[index]) * fitToleranceFraction)
            if Double(abs(fileMs[index] - groupMs)) > tolerance { return nil }
        }
        return ranges
    }

    private static func pairCost(_ fileMs: Int, _ expectedMs: Int) -> Double {
        min(1, Double(abs(fileMs - expectedMs)) / Double(max(expectedMs, 1000)))
    }

    /// Duration-path file order: by (disc, track) tags if every file has a
    /// numeric track and no two (disc, track) pairs are equal (a missing disc
    /// counts as 1); else by trailing filename number if every file has one and
    /// they are all distinct; else by path in natural order (`CD2` before `CD10`).
    private static func durationOrder(_ files: [LoadedTrack]) -> [LoadedTrack] {
        if let keys = trackKeys(files) {
            return zip(files, keys)
                .sorted { ($0.1.disc, $0.1.track) < ($1.1.disc, $1.1.track) }
                .map(\.0)
        }
        if let byURL = FilenameHints.uniqueTrailingNumbers(files.map(\.url)) {
            return files.sorted { (byURL[$0.url] ?? 0) < (byURL[$1.url] ?? 0) }
        }
        return files.sorted {
            $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
        }
    }

    /// Each file's (disc, track) tags, if every file has a track and no two are equal.
    private static func trackKeys(_ files: [LoadedTrack]) -> [(disc: Int, track: Int)]? {
        let keys = files.compactMap { file in
            trackNumber(of: file).map { (disc: discNumber(of: file), track: $0) }
        }
        guard keys.count == files.count,
              Set(keys.map { [$0.disc, $0.track] }).count == files.count else { return nil }
        return keys
    }

    /// Whether Track tags or numbered names give the files' order. If not, `plan` sorted them
    /// by name only, which says nothing about a book's order.
    public static func orderIsKnown(_ ordered: [LoadedTrack]) -> Bool {
        trackKeys(ordered) != nil || FilenameHints.namesCountUp(ordered.map(\.url))
    }

    private struct DiscTrack: Hashable {
        let disc: Int
        let track: Int
    }

    /// Release order: disc by disc, each disc by position (#92).
    private static func discThenPosition(_ a: SourceTrack, _ b: SourceTrack) -> Bool {
        (a.discNumber, a.position) < (b.discNumber, b.position)
    }

    private static func trackNumber(of file: LoadedTrack) -> Int? {
        leadingNumber(file.tags.first(TagKey.track))
    }

    /// The file's Disc tag, or 1 when it has none.
    private static func discNumber(of file: LoadedTrack) -> Int {
        leadingNumber(file.tags.first(TagKey.disc)) ?? 1
    }

    /// The integer before an optional `/total` ("3/12" -> 3, "3" -> 3).
    private static func leadingNumber(_ raw: String?) -> Int? {
        guard let raw, let head = raw.split(separator: "/", omittingEmptySubsequences: false).first
        else { return nil }
        return Int(head.trimmingCharacters(in: .whitespaces))
    }

    private static func makePair(file: LoadedTrack, track: SourceTrack) -> MatchPair {
        MatchPair(
            fileURL: file.url,
            track: track,
            confidence: nameSimilarity(file, track.title),
            fits: nil
        )
    }

    // MARK: - Names

    /// A file whose name scores at least this against a track's title is paired with it
    /// before list order is used.
    static let nameMatchThreshold = 0.8

    /// How many of `files` pair with one of the release's tracks by name, as the music
    /// matcher pairs them (each track used once). Shows which edition holds the files.
    public static func filesFoundByName(release: SourceRelease, files: [LoadedTrack]) -> Int {
        nameMatches(files, release.tracks).count
    }

    /// How many of `files` the release names, and how many of its tracks name none of them.
    public static func editionFit(release: SourceRelease, files: [LoadedTrack]) -> EditionFit {
        let found = filesFoundByName(release: release, files: files)
        return EditionFit(found: found, otherTracks: release.tracks.count - found)
    }

    /// File index -> track index, for each file whose name matches a track's title, best
    /// scores first, so no file or track is used twice.
    private static func nameMatches(_ files: [LoadedTrack], _ tracks: [SourceTrack]) -> [Int: Int] {
        var candidates: [(score: Double, file: Int, track: Int)] = []
        for (fileIndex, file) in files.enumerated() {
            for (trackIndex, track) in tracks.enumerated() {
                let score = nameSimilarity(file, track.title)
                if score >= nameMatchThreshold {
                    candidates.append((score, fileIndex, trackIndex))
                }
            }
        }
        candidates.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.file != $1.file { return $0.file < $1.file }
            return $0.track < $1.track
        }
        var matches: [Int: Int] = [:]
        var usedTracks: Set<Int> = []
        for candidate in candidates
            where matches[candidate.file] == nil && !usedTracks.contains(candidate.track)
        {
            matches[candidate.file] = candidate.track
            usedTracks.insert(candidate.track)
        }
        return matches
    }

    /// How closely the file's Title tag, or its file name when it has no Title, matches
    /// `title`: 0.5 when either is blank.
    private static func nameSimilarity(_ file: LoadedTrack, _ title: String) -> Double {
        let tagTitle = (file.tags.first(TagKey.title) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let names = tagTitle.isEmpty ? fileNameCandidates(file.url) : [tagTitle]
        let wanted = normalizedName(title)
        return names.map { similarity(normalizedName($0), wanted) }.max() ?? 0.5
    }

    /// The file name without its extension, without a leading track number ("07 - Home"),
    /// and the part after its last " - " ("Artist - Home").
    private static func fileNameCandidates(_ url: URL) -> [String] {
        let stem = url.deletingPathExtension().lastPathComponent
        let unnumbered = stem.replacingOccurrences(
            of: #"^\s*\d{1,3}(\s*[-._)]\s*|\s+)"#, with: "", options: .regularExpression
        )
        var names = [stem, unnumbered]
        if let range = unnumbered.range(of: " - ", options: .backwards) {
            names.append(String(unnumbered[range.upperBound...]))
        }
        return names
    }

    /// Lowercased, without accents or apostrophes, other punctuation as single spaces.
    private static func normalizedName(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
        ).lowercased()
        var result = ""
        var lastWasSpace = true
        for character in folded {
            if character == "'" || character == "\u{2019}" { continue }
            if character.isLetter || character.isNumber {
                result.append(character)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let lhs = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rhs = b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0.5 }
        let maxLen = max(lhs.count, rhs.count)
        return 1.0 - Double(levenshtein(lhs, rhs)) / Double(maxLen)
    }

    /// Both strings must be non-empty (`similarity`, the only caller, checks).
    private static func levenshtein(_ a: String, _ b: String) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)

        var previous = Array(0 ... rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)

        for i in 1 ... lhs.count {
            current[0] = i
            for j in 1 ... rhs.count {
                if lhs[i - 1] == rhs[j - 1] {
                    current[j] = previous[j - 1]
                } else {
                    current[j] = 1 + min(previous[j - 1], previous[j], current[j - 1])
                }
            }
            previous = current
        }
        return previous[rhs.count]
    }
}
