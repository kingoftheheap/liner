import AVFoundation
import Foundation
@testable import AudioSplit

/// A "book" of noise bursts with short sentence pauses and a longer one before each chapter,
/// cut into parts at random points. The same seed always gives the same book.
struct MadeUpBook {
    /// The parts in the right order.
    let parts: [URL]
    let chapters: [SplitChapter]
    let folder: URL

    private struct Random: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// `runsOn` is a chapter that starts with no pause before it (0 is the first chapter).
    init(seed: UInt64, chapters count: Int, parts partCount: Int, runsOn: Int? = nil) throws {
        var random = Random(state: seed)
        let rate = 16000.0
        var samples: [Float] = []
        var low: Float = 0
        func add(_ seconds: Double, level: Float) {
            for _ in 0 ..< Int(seconds * rate) {
                let noise = Float(random.next() >> 40) / Float(1 << 23) - 1
                low += 0.25 * (noise - low)
                samples.append(low * level)
            }
        }
        var lengths: [Int] = []
        for chapter in 0 ..< count {
            let start = samples.count
            let talk = Double.random(in: 12 ... 24, using: &random)
            while Double(samples.count - start) / rate < talk {
                add(.random(in: 0.2 ... 0.5, using: &random), level: 0.5)
                let sentenceEnds = Int.random(in: 0 ..< 8, using: &random) == 0
                add(sentenceEnds ? .random(in: 0.3 ... 0.9, using: &random) : 0.1, level: 0.0004)
            }
            if chapter + 1 == runsOn {
                add(0.3, level: 0.5)
            } else {
                add(.random(in: 1 ... 1.8, using: &random), level: 0.0004)
            }
            // The chapter list is a little off, as real ones are.
            let drift = Double.random(in: -0.15 ... 0.15, using: &random)
            lengths.append(Int((Double(samples.count - start) / rate + drift) * 1000))
        }
        chapters = lengths.map { SplitChapter(title: "Chapter", lengthMs: $0) }

        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MadeUpBook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ends = (1 ..< partCount).map { _ in
            Int.random(in: samples.count / 20 ..< samples.count * 19 / 20, using: &random)
        }.sorted() + [samples.count]
        var begin = 0
        var urls: [URL] = []
        for (number, end) in ends.enumerated() {
            let url = folder.appendingPathComponent("\(number).m4a")
            try Self.write(samples[begin ..< end], rate: rate, to: url)
            urls.append(url)
            begin = end
        }
        parts = urls
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    private static func write(_ samples: ArraySlice<Float>, rate: Double, to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
        ])
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { throw CocoaError(.fileWriteUnknown) }
        for (index, sample) in samples.enumerated() {
            channel[index] = sample
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }
}
