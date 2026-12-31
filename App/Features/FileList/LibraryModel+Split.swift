import AudioSplit
import Foundation
import MetaCore
import TagKit
import TagSources

/// Split by chapters (SPL-01..06, #61).
extension LibraryModel {
    /// Whether the Get Tags preview offers a split: an audiobook whose chapters all have
    /// lengths, and files that aren't already one per chapter.
    static func canSplit(_ release: SourceRelease, plan: MatchPlan) -> Bool {
        guard release.isAudiobook, !plan.orderedFiles.isEmpty, release.tracks.count > 1,
              release.tracks.allSatisfy({ $0.durationMs != nil }) else { return false }
        let oneToOne = [.byDuration, .byLength].contains(plan.mode) && plan.unmatchedFiles.isEmpty
            && plan.unmatchedTracks.isEmpty && plan.pairs.count == release.tracks.count
            && plan.pairs.allSatisfy { $0.fits != false }
        return !oneToOne
    }

    /// The order the split screen joins `files` in: theirs when tags or names give one, else
    /// by name, as the screen says. A length match puts unmatched files last, which is no
    /// order at all (#98).
    func splitOrder(_ files: [URL]) -> [URL] {
        fileOrderIsKnown(files) ? files : files.sorted(by: AudioLibraryScanner.finderOrder)
    }

    /// The files sorted by the numbers their names end in, when those count 1 by 1, so the
    /// names give the book's order. Unique numbers that don't count ("x4821") give none (#98).
    private static func namesOrder(_ files: [URL]) -> [URL]? {
        guard let numbers = FilenameHints.uniqueTrailingNumbers(files) else { return nil }
        let sorted = files.sorted { (numbers[$0] ?? 0) < (numbers[$1] ?? 0) }
        return FilenameHints.namesCountUp(sorted) ? sorted : nil
    }

    func planSplit(_ release: SourceRelease, files: [URL],
                   progress: @escaping @Sendable (Double) -> Void) async throws -> SplitPlan
    {
        guard !canSave else { throw SplitRefusal.unsavedEdits }
        // The joined order comes from Track tags first; a wrong one still has the right
        // total length, so it is checked against the file names.
        if let byName = Self.namesOrder(files), byName != files {
            throw SplitRefusal.orderUnclear
        }
        let (chapters, introMs, outroMs) = Self.splitChapters(release)
        return try await splitWork {
            try ChapterSplitter.plan(files: files, chapters: chapters, introMs: introMs,
                                     outroMs: outroMs, progress: progress)
        }
    }

    /// An order for `files` worked out from the chapter cuts, when neither tags nor names give
    /// one (#68). Nil when the order is known, there are too many files, or no order stands out.
    func suggestSplitOrder(_ release: SourceRelease, files: [URL],
                           progress: @escaping @Sendable (Double) -> Void) async throws
        -> SplitOrder.Suggestion?
    {
        guard !canSave else { throw SplitRefusal.unsavedEdits }
        guard (2 ... SplitOrder.maxFiles).contains(files.count),
              !fileOrderIsKnown(files),
              Self.namesOrder(files) == nil else { return nil }
        let (chapters, introMs, outroMs) = Self.splitChapters(release)
        return try await splitWork {
            try SplitOrder.suggest(files: files, chapters: chapters, introMs: introMs,
                                   outroMs: outroMs, progress: progress)
        }
    }

    private static func splitChapters(_ release: SourceRelease)
        -> (chapters: [SplitChapter], introMs: Int, outroMs: Int)
    {
        let chapters = release.tracks
            .sorted { ($0.discNumber, $0.position) < ($1.discNumber, $1.position) }
            .map { SplitChapter(title: $0.title, lengthMs: $0.durationMs ?? 0) }
        let trim = release.durationTrim
        return (chapters, trim?.introMs ?? 0, trim?.outroMs ?? 0)
    }

    /// Whether tags or names give the order of `files`. If not, the person has to confirm it:
    /// a wrong order still has the right total length.
    func fileOrderIsKnown(_ files: [URL]) -> Bool {
        let byURL = Dictionary(tracks.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        return ReleaseMatcher.orderIsKnown(files.map {
            byURL[$0] ?? LoadedTrack(url: $0, tags: TrackTags())
        })
    }

    static func splitFolder(for release: SourceRelease, files: [URL]) -> URL {
        let holding = files[0].deletingLastPathComponent()
        let beside = holding.deletingLastPathComponent()
        let parent = FileManager.default.isWritableFile(atPath: beside.path) ? beside : holding
        let title = ChapterSplitter.shortened(sanitizeFilename(release.title), to: 200)
        let name = title.isEmpty ? String(localized: "Chapters")
            : String(localized: "\(title) – Chapters")
        return ChapterSplitter.freeName(parent.appendingPathComponent(name))
    }

    /// Writes the new files with their tags and cover, then opens them in the list.
    func performSplit(_ plan: SplitPlan, release: SourceRelease, fields: ReleaseFieldOptions,
                      cover: Data?, folder: URL,
                      progress: @escaping @Sendable (Double) -> Void) async throws
    {
        guard !canSave else { throw SplitRefusal.unsavedEdits }
        let id3 = id3SaveOptions
        let sourceCover = cover.flatMap { data in
            Self.decodedImageMimeType(data).map { (data: data, mime: $0) }
        }
        let originals = plan.sources.map(\.url)
        let edits = audiobookEdits(release: release, fields: fields, url: folder)
        let bookValues = Dictionary(edits.map { ($0.key, $0.values) }, uniquingKeysWith: { $1 })
        let made = try await splitWork {
            try ChapterSplitter.write(plan, to: folder, tag: { url, part in
                let original = originals[part.sourceIndex]
                var tags = Self.tagsKept(TagStore.read(url: original)?.tags ?? TrackTags())
                for (key, value) in bookValues { tags.setValues(value, forKey: key) }
                tags.setValues(part.title.isEmpty ? [] : [part.title], forKey: TagKey.title)
                tags.setValues([String(part.id)], forKey: TagKey.track)
                let art = sourceCover ?? TagStore.readCover(url: original)
                    .map { (data: $0.data, mime: $0.mimeType) }
                // A new file, so there is nothing to back up.
                try TagStore.write(
                    track: LoadedTrack(url: url, tags: tags), baseline: TrackTags(),
                    coverChange: art.map { .set(data: $0.data, mimeType: $0.mime) },
                    backup: nil, id3: id3
                )
            }, progress: progress)
        }
        await loadFiles(made, selectingAll: true)
        completedGuideSteps.formUnion([.getTags, .save])
        if let name = made.first?.deletingLastPathComponent().lastPathComponent {
            showFlash(String(localized: "Made \(CountText.files(made.count)) in “\(name)”."))
        }
    }

    /// The old file's tags without those that describe that file or its recording rather
    /// than the book (#98).
    nonisolated static func tagsKept(_ tags: TrackTags) -> TrackTags {
        let old: Set = [TagKey.title, TagKey.track, TagKey.disc, "TRACKTOTAL", "TOTALTRACKS",
                        "DISCTOTAL", "TOTALDISCS", "LENGTH", "TITLESORT", "SUBTITLE",
                        "DISCSUBTITLE", "ISRC", "MUSICBRAINZ_TRACKID",
                        "MUSICBRAINZ_RELEASETRACKID", "ACOUSTID_ID", "ACOUSTID_FINGERPRINT"]
        return TrackTags(fields: tags.fields.filter { key, _ in
            !old.contains(key) && !key.contains("ITUNSMPB") && !key.contains("ITUNNORM")
                && !key.contains("MEDIAMARKERS") && !key.hasPrefix("REPLAYGAIN_TRACK")
                && !key.hasPrefix("LYRICS")
        })
    }

    /// Runs split work off the main thread; cancelled with the calling task, or by Quit.
    private func splitWork<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws
        -> T
    {
        let task = Task.detached(priority: .userInitiated) { try body() }
        runningSplit = Task { await withTaskCancellationHandler {
            _ = try? await task.value
        } onCancel: { task.cancel() } }
        defer { runningSplit = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: {
            task.cancel()
        }
    }
}

/// Reasons the app refuses a split before any audio is read.
enum SplitRefusal: Error {
    case unsavedEdits, orderUnclear
}
