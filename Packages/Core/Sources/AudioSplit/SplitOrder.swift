import Foundation

/// Works out the order of long parts when nothing else gives it (SPL-04, #68). The right
/// order is the one in which every chapter cut lands in a pause about as far from its listed
/// time as the others do, because the chapter list drifts by one amount, not by a different
/// amount at each cut. A wrong order puts the cuts at unrelated places.
public enum SplitOrder {
    /// More files than this are not searched: the number of orders grows too fast.
    public static let maxFiles = 8
    /// The best order's cuts may differ by at most this many seconds in how far they moved.
    static let maxSpread = 1.5
    /// The next best order must be at least this many seconds worse.
    static let minGap = 0.5
    /// With fewer chapter cuts than this, too many orders fit by chance.
    static let minCuts = 3

    /// A suggested order and the evidence for it.
    public struct Suggestion: Sendable, Equatable {
        /// The files in the suggested order.
        public let files: [URL]
        /// How much the cuts' moves differ in this order, in seconds.
        public let spread: Double
        /// The same for the next best order.
        public let nextSpread: Double
    }

    /// The order that fits the chapter list clearly better than any other, or
    /// nil when there are fewer than 2 or more than `maxFiles` files, fewer than `minCuts`
    /// chapter cuts, only one valid order, or no order clearly wins.
    /// Throws what `ChapterSplitter.plan` throws, and `CancellationError` when cancelled.
    public static func suggest(files: [URL], chapters: [SplitChapter], introMs: Int = 0,
                               outroMs: Int = 0,
                               progress: @Sendable (Double) -> Void = { _ in }) throws
        -> Suggestion?
    {
        guard (2 ... maxFiles).contains(files.count),
              chapters.count - 1 >= minCuts else { return nil }
        let sources = try files.map(SplitSource.init)
        guard let first = sources.first else { return nil }
        guard sources.allSatisfy({ $0.matches(first) }) else { throw SplitError.mixedFormats }
        let schedule = try SplitSchedule(
            chapters: chapters, totalSeconds: sources.reduce(0) { $0 + $1.seconds },
            introMs: introMs, outroMs: outroMs
        )
        var search = Search(sources: sources, schedule: schedule)
        try search.run(progress: progress)
        guard let best = search.best, let next = search.second,
              isClear(best: best.spread, next: next.spread) else { return nil }
        return Suggestion(files: best.order.map { files[$0] }, spread: best.spread,
                          nextSpread: next.spread)
    }

    /// Whether the best spread is small enough and the next one far enough behind. With no
    /// next order there is nothing to compare against, so it is not clear.
    static func isClear(best: Double, next: Double?) -> Bool {
        guard best <= maxSpread, let next else { return false }
        return next - best >= minGap
    }

    private struct Result {
        let spread: Double
        let order: [Int]
    }

    private struct Search {
        let sources: [SplitSource]
        let schedule: SplitSchedule
        var best: Result?
        var second: Result?
        /// Loudness by file and the piece of it, in centiseconds.
        var levels: [String: [Double]] = [:]
        /// How far a window's cut moves, by window and the pieces its audio is made of.
        var cuts: [String: Double?] = [:]
        var finished = 0

        var cutLimit: Double { second?.spread ?? .infinity }

        mutating func run(progress: @Sendable (Double) -> Void) throws {
            var done = Set<Int>()
            try place(
                [],
                end: 0,
                low: .infinity,
                high: -.infinity,
                done: &done,
                top: true,
                progress: progress
            )
        }

        /// Places each unused file next. `done` holds the windows already measured.
        mutating func place(_ prefix: [Int], end: Double, low: Double, high: Double,
                            done: inout Set<Int>,
                            top: Bool, progress: (Double) -> Void) throws
        {
            for file in sources.indices where !prefix.contains(file) {
                try Task.checkCancellation()
                let order = prefix + [file]
                let newEnd = end + sources[file].seconds
                let last = order.count == sources.count
                var low = low, high = high
                var measured: [Int] = []
                var dropped = false
                for window in 1 ..< schedule.boundaries.count - 1 where !done.contains(window) {
                    let range = schedule.window(window)
                    guard last || range.upperBound <= newEnd else { continue }
                    guard let moved = try cutMove(window, range: range, order: order) else {
                        dropped = true
                        break
                    }
                    measured.append(window)
                    low = min(low, moved)
                    high = max(high, moved)
                    if high - low >= cutLimit { dropped = true; break }
                }
                if !dropped {
                    if last {
                        record(Result(spread: max(0, high - low), order: order))
                    } else {
                        var next = done.union(measured)
                        try place(
                            order,
                            end: newEnd,
                            low: low,
                            high: high,
                            done: &next,
                            top: false,
                            progress: progress
                        )
                    }
                }
                if top {
                    finished += 1
                    progress(Double(finished) / Double(sources.count))
                }
            }
        }

        mutating func record(_ result: Result) {
            if let best, result.spread >= best.spread {
                if result.spread < (second?.spread ?? .infinity) { second = result }
            } else {
                second = best
                best = result
            }
        }

        /// How far the cut of `window` lands from its listed time in `order`, or nil when its
        /// audio holds no pause.
        mutating func cutMove(_ window: Int, range: ClosedRange<Double>,
                              order: [Int]) throws -> Double?
        {
            var pieces: [(file: Int, from: Double, to: Double)] = []
            var begin = 0.0
            for file in order {
                let end = begin + sources[file].seconds
                if range.lowerBound < end, range.upperBound > begin {
                    pieces.append((file, max(range.lowerBound, begin) - begin,
                                   min(range.upperBound, end) - begin))
                }
                begin = end
            }
            let key = "\(window)|" + pieces
                .map { "\($0.file)@\(Self.cs($0.from))-\(Self.cs($0.to))" }
                .joined(separator: ",")
            if let known = cuts[key] { return known }
            var values: [Double] = []
            for piece in pieces {
                let id = "\(piece.file)@\(Self.cs(piece.from))-\(Self.cs(piece.to))"
                if let known = levels[id] {
                    values += known
                } else {
                    let found = try PauseFinder.levels(sources[piece.file], from: piece.from,
                                                       to: piece.to)
                    levels[id] = found
                    values += found
                }
            }
            let result = PauseFinder.find(values).map {
                range.lowerBound + $0.offset - schedule.boundaries[window]
            }
            cuts[key] = .some(result)
            return result
        }

        static func cs(_ seconds: Double) -> Int { Int((seconds * 100).rounded()) }
    }
}
