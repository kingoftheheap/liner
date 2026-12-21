import AVFoundation
import Foundation

/// Works out the order of long parts when nothing else gives it (SPL-04, #68). The right
/// order is the one in which every chapter cut lands in a pause about as far from its listed
/// time as the others do, because the chapter list drifts by one amount, not by a different
/// amount at each cut. A wrong order puts the cuts at unrelated places.
///
/// A chapter can also start with no pause before it. Its cut then finds nothing, or a pause
/// between two sentences, and the right order looks worse than it is. So every other order is
/// also compared with its one worst cut left out, and nothing is suggested when one of them is
/// then as even as the best.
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
    /// chapter cuts, only one valid order, or no order clearly wins, also with one cut of the
    /// other orders left out.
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
              isClear(best: best.spread, next: next.spread),
              !search.hasRival(to: best) else { return nil }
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

    /// How far an order's cuts moved: the two smallest and two largest moves, and how many
    /// cuts found no pause.
    private struct Moves {
        var low = Double.infinity, secondLow = Double.infinity
        var high = -Double.infinity, secondHigh = -Double.infinity
        var missing = 0

        mutating func add(_ move: Double?) {
            guard let move else { missing += 1; return }
            if move < low { (low, secondLow) = (move, low) }
            else { secondLow = min(secondLow, move) }
            if move > high { (high, secondHigh) = (move, high) } else {
                secondHigh = max(secondHigh, move)
            }
        }

        /// Infinite when a cut found no pause: such an order is never suggested.
        var spread: Double { missing == 0 ? high - low : .infinity }

        /// The smallest spread with one cut left out, which has to be the one with no pause.
        var looseSpread: Double {
            switch missing {
            case 0: min(secondHigh - low, high - secondLow)
            case 1: high - low
            default: .infinity
            }
        }
    }

    private struct Search {
        let sources: [SplitSource]
        let schedule: SplitSchedule
        var best: Result?
        var second: Result?
        /// The two orders that are the most even with one cut left out.
        var loose: [Result] = []
        /// The files read so far, kept open.
        var open: [Int: AVAudioFile] = [:]
        /// Loudness by file and the piece of it, in centiseconds.
        var levels: [String: [Double]] = [:]
        /// How far a window's cut moves, by window and the pieces its audio is made of.
        var cuts: [String: Double?] = [:]
        var finished = 0

        /// Leaving a cut out must still leave `minCuts`, or too many orders fit by chance.
        var comparesLoosely: Bool { schedule.boundaries.count - 2 > SplitOrder.minCuts }

        mutating func run(progress: @Sendable (Double) -> Void) throws {
            try place([], end: 0, moves: Moves(), done: [], progress: progress)
        }

        /// Whether another order is as even as `best` with one cut left out.
        func hasRival(to best: Result) -> Bool {
            loose.contains { $0.order != best.order && $0.spread <= best.spread }
        }

        /// Whether an order with these moves so far can still change the answer. Adding a cut
        /// never makes either spread smaller.
        func matters(_ moves: Moves) -> Bool {
            if moves.spread < second?.spread ?? .infinity { return true }
            guard comparesLoosely else { return false }
            return moves.looseSpread <= min(best?.spread ?? .infinity, SplitOrder.maxSpread)
                && (loose.count < 2 || moves.looseSpread < loose[1].spread)
        }

        /// Places each unused file next. `done` holds the windows already measured.
        mutating func place(_ prefix: [Int], end: Double, moves: Moves, done: Set<Int>,
                            progress: (Double) -> Void) throws
        {
            for file in sources.indices where !prefix.contains(file) {
                try Task.checkCancellation()
                let order = prefix + [file]
                let newEnd = end + sources[file].seconds
                let last = order.count == sources.count
                var moves = moves, done = done
                for window in 1 ..< schedule.boundaries.count - 1 where !done.contains(window) {
                    let range = schedule.window(window)
                    guard last || range.upperBound <= newEnd else { continue }
                    try moves.add(cutMove(window, range: range, order: order))
                    done.insert(window)
                    guard matters(moves) else { break }
                }
                if matters(moves) {
                    if last {
                        record(moves, order: order)
                    } else {
                        try place(order, end: newEnd, moves: moves, done: done, progress: progress)
                    }
                }
                if prefix.isEmpty {
                    finished += 1
                    progress(Double(finished) / Double(sources.count))
                }
            }
        }

        mutating func record(_ moves: Moves, order: [Int]) {
            if moves.missing == 0 {
                let result = Result(spread: max(0, moves.spread), order: order)
                if let best, result.spread >= best.spread {
                    if result.spread < second?.spread ?? .infinity { second = result }
                } else {
                    second = best
                    best = result
                }
            }
            if comparesLoosely, moves.missing <= 1 {
                loose.append(Result(spread: max(0, moves.looseSpread), order: order))
                loose.sort { $0.spread < $1.spread }
                loose = Array(loose.prefix(2))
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
                    let file = try open[piece.file]
                        ?? AVAudioFile(forReading: sources[piece.file].url)
                    open[piece.file] = file
                    let found = try PauseFinder.levels(file, from: piece.from, to: piece.to)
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
