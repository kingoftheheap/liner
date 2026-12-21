import AVFoundation
import Foundation

/// How sure a cut is: in a pause that stands out, in one that doesn't, or in none.
public enum PauseResult: String, Sendable { case clear, unclear, none }

/// Finds where to cut near a listed start (SPL-03).
enum PauseFinder {
    static let hop = 0.01
    static let shortestPause = 0.5
    /// A clear pause is at least this many times as long as the next longest one nearby.
    static let clearRatio = 1.4

    /// `levels` are loudness values in dB, one per `hop`. Returns the middle of the longest
    /// pause as an offset in seconds from the start of the window.
    static func find(_ levels: [Double]) -> (offset: Double, result: PauseResult)? {
        guard levels.count > 20 else { return nil }
        let sorted = levels.sorted()
        let floor = sorted[sorted.count / 20], speech = sorted[sorted.count * 9 / 10]
        guard speech - floor > 10 else { return nil }
        let limit = floor + (speech - floor) * 0.35
        var runs: [Range<Int>] = []
        var start: Int?
        var loud = 0
        for (index, level) in levels.enumerated() {
            if level <= limit {
                if start == nil { start = index }
                loud = 0
            } else if let begun = start {
                loud += 1
                // A click of up to 20 ms doesn't end a pause.
                if loud > 2 {
                    runs.append(begun ..< (index - loud + 1))
                    start = nil
                    loud = 0
                }
            }
        }
        if let start { runs.append(start ..< (levels.count - loud)) }
        let byLength = runs.sorted { $0.count > $1.count }
        guard let best = byLength.first,
              Double(best.count) * hop >= shortestPause else { return nil }
        let second = byLength.dropFirst().first?.count ?? 0
        let clear = Double(best.count) >= Double(second) * clearRatio
        return (Double(best.lowerBound + best.upperBound) / 2 * hop, clear ? .clear : .unclear)
    }

    /// Loudness of `source` between two times, one value per `hop`.
    static func levels(_ source: SplitSource, from: Double, to: Double) throws -> [Double] {
        try levels(AVAudioFile(forReading: source.url), from: from, to: to)
    }

    /// The same for an open file: opening a long MP3 for every read is slow.
    static func levels(_ file: AVAudioFile, from: Double, to: Double) throws -> [Double] {
        let rate = file.processingFormat.sampleRate
        let start = max(0, AVAudioFramePosition(from * rate))
        let end = min(file.length, AVAudioFramePosition(to * rate))
        guard start < end,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(end - start))
        else { return [] }
        file.framePosition = start
        try file.read(into: buffer, frameCount: AVAudioFrameCount(end - start))
        guard let data = buffer.floatChannelData else { return [] }
        let step = Int(rate * hop), channels = Int(file.processingFormat.channelCount)
        return stride(from: 0, to: Int(buffer.frameLength) - step + 1, by: step).map { offset in
            var sum = 0.0
            for channel in 0 ..< channels {
                for frame in offset ..< offset + step {
                    let value = Double(data[channel][frame])
                    sum += value * value
                }
            }
            return max(-80, 10 * log10(sum / Double(step * channels) + 1e-12))
        }
    }
}
