import Foundation
import MetaCore

/// One entry of the chapter list.
public struct SplitChapter: Sendable, Equatable {
    public let title: String
    public let lengthMs: Int

    public init(title: String, lengthMs: Int) {
        self.title = title
        self.lengthMs = lengthMs
    }
}

/// Where each chapter should start in the joined files, worked out from lengths alone
/// (SPL-02). Pure logic: no audio is read here.
struct SplitSchedule: Equatable {
    /// Largest allowed difference, in seconds, between the files and the chapter list.
    static let maxDifference = 5.0

    /// Start of each chapter in seconds, then the end of the last one.
    let boundaries: [Double]
    /// The files' total length minus the chapter list's, in seconds.
    let difference: Double

    /// `introMs` and `outroMs` are the publisher's opening and closing. The files may or may
    /// not hold them, so the combination closest to the files' total length is used.
    init(chapters: [SplitChapter], totalSeconds: Double, introMs: Int, outroMs: Int) throws {
        guard !chapters.isEmpty, chapters.allSatisfy({ $0.lengthMs > 0 }) else {
            throw SplitError.noChapterLengths
        }
        let lengths = chapters.map { Double($0.lengthMs) / 1000 }
        let extra = totalSeconds - lengths.reduce(0, +)
        let intro = Double(introMs) / 1000, outro = Double(outroMs) / 1000
        var trimmedIntro = 0.0
        var difference = extra
        for (start, end) in [(intro, 0), (0, outro), (intro, outro)]
            where abs(extra + start + end) < abs(difference)
        {
            trimmedIntro = start
            difference = extra + start + end
        }
        guard abs(difference) <= Self.maxDifference else {
            throw SplitError.lengthMismatch(differenceMs: Int((difference * 1000).rounded()))
        }
        var boundaries = [0.0]
        var time = -trimmedIntro
        for length in lengths.dropLast() {
            time += length
            boundaries.append(time)
        }
        boundaries.append(totalSeconds)
        guard zip(boundaries, boundaries.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw SplitError.noChapterLengths
        }
        self.boundaries = boundaries
        self.difference = difference
    }

    /// Where to look for a pause around chapter `index`'s start: a few seconds each way plus
    /// the length difference, never past the middle of a neighbouring chapter.
    func window(_ index: Int) -> ClosedRange<Double> {
        let time = boundaries[index]
        let reach = 3 + abs(difference)
        return max(time - reach, (boundaries[index - 1] + time) / 2)
            ... min(time + reach, (time + boundaries[index + 1]) / 2)
    }

    /// "03 Title.mp3", or "03.mp3" without a title.
    static func fileName(_ number: Int, of count: Int, title: String, ext: String) -> String {
        let width = max(2, String(count).count)
        let digits = String(number)
        let padded = String(repeating: "0", count: max(0, width - digits.count)) + digits
        let clean = sanitizeFilename(title)
        let stem = clean.isEmpty ? padded : "\(padded) \(clean)"
        return ChapterSplitter.shortened(stem, to: 254 - ext.utf16.count) + "." + ext
    }
}
