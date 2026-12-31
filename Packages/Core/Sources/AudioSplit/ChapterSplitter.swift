import Foundation

/// One new file: its name, where it starts, and the packets it is made of.
public struct SplitPart: Sendable, Equatable, Identifiable {
    public let id: Int
    public let title: String
    public let fileName: String
    /// Where the part starts in the joined audio, and how long it is.
    public let start: Double
    public let length: Double
    /// Where the chapter list says it starts.
    public let listedStart: Double
    /// nil for the first part, which starts with the first file.
    public let pause: PauseResult?
    /// Index of the original file the part starts in.
    public let sourceIndex: Int
    let packets: [(source: Int, range: Range<Int64>)]

    public static func == (a: SplitPart, b: SplitPart) -> Bool {
        a.id == b.id && a.fileName == b.fileName && a.start == b.start && a.length == b.length
    }
}

public struct SplitPlan: Sendable, Equatable {
    public let sources: [SplitSource]
    public let parts: [SplitPart]
    /// Files' total minus the chapter list's total.
    public let differenceMs: Int
    public var needsCare: Bool {
        let cuts = parts.filter { $0.pause != nil }
        return cuts.filter { $0.pause != .clear }.count * 2 > cuts.count
    }
}

/// Cuts an audiobook's files into one file per listed chapter by copying the compressed
/// audio packets unchanged (SPL-01..06, #61). Nothing is decoded and encoded again.
public enum ChapterSplitter {
    // MARK: Plan

    /// Works out the new files. Reads the originals' packet layout, and decodes a few
    /// seconds around each listed start to put the cut in a pause (SPL-03).
    public static func plan(files: [URL], chapters: [SplitChapter], introMs: Int = 0,
                            outroMs: Int = 0,
                            progress: @Sendable (Double) -> Void = { _ in }) throws -> SplitPlan
    {
        let sources = try files.map(SplitSource.init)
        guard let first = sources.first else { throw SplitError.noChapterLengths }
        guard sources.allSatisfy({ $0.matches(first) }) else { throw SplitError.mixedFormats }
        let schedule = try SplitSchedule(
            chapters: chapters, totalSeconds: sources.reduce(0) { $0 + $1.seconds },
            introMs: introMs, outroMs: outroMs
        )

        var cuts = [Cut(source: 0, packet: first.packets.lowerBound, pause: nil)]
        for index in chapters.indices.dropFirst() {
            try Task.checkCancellation()
            let window = schedule.window(index)
            let found = try PauseFinder.find(levels(sources, in: window))
            let time = found.map { window.lowerBound + $0.offset } ?? schedule.boundaries[index]
            let (source, packet) = locate(time, in: sources)
            cuts.append(Cut(source: source, packet: packet,
                            pause: found?.result ?? PauseResult.none))
            progress(Double(index) / Double(chapters.count))
        }

        var parts: [SplitPart] = []
        var start = 0.0
        for (index, chapter) in chapters.enumerated() {
            let packets = packets(from: cuts[index],
                                  to: index + 1 < cuts.count ? cuts[index + 1] : nil,
                                  sources: sources)
            let count = packets.reduce(0) { $0 + $1.range.count }
            guard let begins = packets.first else { throw SplitError.noChapterLengths }
            let length = Double(count * first.framesPerPacket) / first.sampleRate
            parts.append(SplitPart(
                id: index + 1, title: chapter.title,
                fileName: SplitSchedule.fileName(index + 1, of: chapters.count,
                                                 title: chapter.title,
                                                 ext: first.url.pathExtension),
                start: start, length: length, listedStart: schedule.boundaries[index],
                pause: cuts[index].pause, sourceIndex: begins.source, packets: packets
            ))
            start += length
        }
        return SplitPlan(sources: sources, parts: parts,
                         differenceMs: Int((schedule.difference * 1000).rounded()))
    }

    private struct Cut {
        let source: Int
        let packet: Int64
        let pause: PauseResult?
    }

    /// `name` cut at a whole character to `limit` UTF-16 units of the decomposed form,
    /// which is how the file system counts a name's length (#38).
    public static func shortened(_ name: String, to limit: Int) -> String {
        var short = name
        while short.decomposedStringWithCanonicalMapping.utf16.count > limit, !short.isEmpty {
            short.removeLast()
        }
        return short.trimmingCharacters(in: .whitespaces)
    }

    private static func levels(_ sources: [SplitSource],
                               in window: ClosedRange<Double>) throws -> [Double]
    {
        var result: [Double] = []
        var begin = 0.0
        for source in sources {
            let end = begin + source.seconds
            if window.lowerBound < end, window.upperBound > begin {
                result += try PauseFinder.levels(
                    source,
                    from: max(window.lowerBound, begin) - begin,
                    to: min(window.upperBound, end) - begin
                )
            }
            begin = end
        }
        return result
    }

    private static func locate(_ time: Double, in sources: [SplitSource]) -> (Int, Int64) {
        var begin = 0.0
        for (index, source) in sources.enumerated() {
            if time < begin + source.seconds || index == sources.count - 1 {
                let frames = (time - begin) * source.sampleRate + Double(source.priming)
                let packet = Int64((frames / Double(source.framesPerPacket)).rounded())
                return (
                    index,
                    min(max(packet, source.packets.lowerBound), source.packets.upperBound)
                )
            }
            begin += source.seconds
        }
        return (0, 0)
    }

    private static func packets(from: Cut, to: Cut?,
                                sources: [SplitSource]) -> [(source: Int, range: Range<Int64>)]
    {
        (from.source ... (to?.source ?? sources.count - 1)).compactMap { index in
            let whole = sources[index].packets
            let low = index == from.source ? from.packet : whole.lowerBound
            let high = index == to?.source ? (to?.packet ?? whole.upperBound) : whole.upperBound
            return low < high ? (index, low ..< high) : nil
        }
    }

    // MARK: Write

    /// Writes the parts into a hidden folder beside `folder`, lets `tag` write each one's
    /// tags, checks them, and only then gives the folder its name. Returns the new files.
    /// The originals are only ever read. On any failure or a cancel nothing is left behind.
    public static func write(_ plan: SplitPlan, to folder: URL,
                             tag: (URL, SplitPart) throws -> Void = { _, _ in },
                             progress: @Sendable (Double) -> Void = { _ in }) throws -> [URL]
    {
        let fm = FileManager.default
        for source in plan.sources {
            let (size, date) = SplitSource.stamp(source.url)
            guard size == source.byteCount, date == source.modified else {
                throw SplitError.sourceChanged(source.url.lastPathComponent)
            }
        }
        let parent = folder.deletingLastPathComponent()
        let needed = plan.sources.reduce(0) { $0 + $1.byteCount } + 50_000_000
        if let free = try? parent.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity, Int64(free) < needed
        {
            throw SplitError.notEnoughSpace
        }
        // Every packet is in exactly one part.
        let planned = plan.parts.flatMap(\.packets).reduce(0) { $0 + $1.range.count }
        guard planned == plan.sources.reduce(0, { $0 + $1.packets.count }) else {
            throw SplitError.checkFailed("split plan")
        }

        removeLeftoverStaging(in: parent)
        let staging = parent.appendingPathComponent("\(stagingPrefix)\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var finished = false
        defer { if !finished { try? fm.removeItem(at: staging) } }

        for (index, part) in plan.parts.enumerated() {
            try Task.checkCancellation()
            let url = staging.appendingPathComponent(part.fileName)
            switch plan.sources[part.sourceIndex].format {
            case .mp3: try MP3Writer.write(part, sources: plan.sources, to: url)
            case .aac: try M4AWriter.write(part, sources: plan.sources, to: url)
            }
            try tag(url, part)
            let written = try SplitSource(url: url)
            // The new file holds exactly the packets planned for it.
            guard written.packets.count == part.packets.reduce(0, { $0 + $1.range.count }) else {
                throw SplitError.checkFailed(part.fileName)
            }
            progress(Double(index + 1) / Double(plan.parts.count))
        }
        try Task.checkCancellation()
        let final = freeName(folder)
        try fm.moveItem(at: staging, to: final)
        finished = true
        return plan.parts.map { final.appendingPathComponent($0.fileName) }
    }

    private static let stagingPrefix = ".liner-split-"

    /// Removes staging folders that a crash or force quit left in `parent` (#98). Only those
    /// untouched for an hour: a split writes a file every few seconds, so one that is still
    /// running elsewhere is never removed.
    static func removeLeftoverStaging(in parent: URL, now: Date = Date()) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { return }
        for name in names where name.hasPrefix(stagingPrefix)
            && UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil
        {
            let url = parent.appendingPathComponent(name)
            guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate]
                as? Date, now.timeIntervalSince(modified) > 3600 else { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// `folder`, or "folder 2", "folder 3"… when it exists.
    public static func freeName(_ folder: URL) -> URL {
        var candidate = folder
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.deletingLastPathComponent()
                .appendingPathComponent("\(folder.lastPathComponent) \(number)")
            number += 1
        }
        return candidate
    }
}
