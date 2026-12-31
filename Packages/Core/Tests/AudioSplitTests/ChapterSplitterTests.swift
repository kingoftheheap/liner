import Accelerate
import AVFoundation
import Foundation
import Testing
@testable import AudioSplit

/// Cuts the generated "book" in Fixtures/split (scripts/make-split-fixtures.py): 4 files that
/// end at 10, 15, 24 and 30 s, and 4 chapters that start at 0, 3, 17 and 22 s, each after a
/// 1.2 s pause. Chapter 2 covers three files, chapter 3 lies inside one, chapter 4 covers two.
private enum Book {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AudioSplitTests
        .appendingPathComponent("../../../../Fixtures/split").standardizedFileURL
    static let starts = [0.0, 3, 17, 22]
    static let chapters = zip(["Opening", "One", "Two", "Three"], [3000, 14000, 5000, 8000])
        .map { SplitChapter(title: $0, lengthMs: $1) }

    static func files(_ kind: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent(kind), includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("Part") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

private func inTempFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("liner-split-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// Decodes `count` samples from `seconds` on. Starts half a second earlier and drops that: an
/// MP3 frame can need bytes from the frames before it, so a jump decodes wrongly at first.
private func samples(_ url: URL, at seconds: Double, count: Int) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let start = Int(seconds * file.processingFormat.sampleRate)
    let lead = min(start, Int(file.processingFormat.sampleRate / 2))
    file.framePosition = AVAudioFramePosition(start - lead)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                               frameCapacity: AVAudioFrameCount(count + lead)))
    try file.read(into: buffer, frameCount: AVAudioFrameCount(count + lead))
    let channel = try #require(buffer.floatChannelData)[0]
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        .dropFirst(lead))
}

/// Where `needle` fits best in `hay`, and how well (1 = the same).
private func match(_ needle: [Float], in hay: [Float]) throws -> (offset: Int, value: Float) {
    let count = hay.count - needle.count + 1
    try #require(count > 0)
    var dots = [Float](repeating: 0, count: count)
    vDSP_conv(hay, 1, needle, 1, &dots, 1, vDSP_Length(count), vDSP_Length(needle.count))
    let own = vDSP.sumOfSquares(needle)
    var sums = [0.0]
    for value in hay {
        sums.append((sums.last ?? 0) + Double(value * value))
    }
    var best = (offset: 0, value: Float(-1))
    for offset in 0 ..< count {
        let energy = Float(sums[offset + needle.count] - sums[offset])
        let value = dots[offset] / (own * energy + 1e-12).squareRoot()
        if value > best.value { best = (offset, value) }
    }
    return best
}

/// `late` makes the chapter list wrong from chapter 2 on, as real ones are.
@Test(arguments: ["mono", "stereo-vbr", "stereo"], [0, 600])
func newFilesHoldTheOriginalAudio(kind: String, late: Int) throws {
    let files = try Book.files(kind)
    let before = try files.map { try Data(contentsOf: $0) }
    var chapters = Book.chapters
    chapters[0] = SplitChapter(title: "Opening", lengthMs: 3000 + late)
    let plan = try ChapterSplitter.plan(files: files, chapters: chapters)
    for (part, start) in zip(plan.parts, Book.starts).dropFirst() {
        #expect(part.pause == .clear)
        #expect(part.start > start - 1.2 && part.start < start + 0.15,
                "\(part.fileName) starts at \(part.start)")
    }
    #expect(plan.parts.map { $0.packets.map(\.source) } == [[0], [0, 1, 2], [2], [2, 3]])

    try inTempFolder { folder in
        let made = try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"))
        #expect(made.map(\.lastPathComponent)
            == plan.parts.map(\.fileName))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Out"])
        #expect(try files.map { try Data(contentsOf: $0) } == before)

        var compared = 0
        for (url, part) in zip(made, plan.parts) {
            let file = try AVAudioFile(forReading: url)
            let real = Double(file.length) / file.processingFormat.sampleRate
            #expect(abs(real - part.length) < 0.06)
            var begin = 0.0
            for piece in part.packets {
                let source = plan.sources[piece.source]
                let rate = source.sampleRate, size = Double(source.framesPerPacket)
                let length = Double(piece.range.count) * size / rate
                let local = (Double(piece.range.lowerBound) * size - Double(source.priming)) / rate
                // Just after each cut or join, along the piece, and just before its end.
                for at in stride(from: 0.2, to: length - 0.35, by: 0.7) {
                    let needle = try samples(url, at: begin + at, count: 3000)
                    guard needle.contains(where: { abs($0) > 0.05 }) else { continue }
                    let from = max(0, local + at - 0.1)
                    let found = try match(needle, in: samples(source.url, at: from, count: 9000))
                    let shift = from + Double(found.offset) / rate - local - at
                    compared += 1
                    #expect(found.value > 0.99, "\(part.fileName) at \(begin + at)")
                    #expect(abs(shift) < 0.001, "\(part.fileName) at \(begin + at)")
                }
                begin += length
            }
        }
        #expect(compared > 20)
    }
}

/// A silent constant-bitrate MP3 (64 kbit/s, 44.1 kHz). Its frames are 208 or 209 bytes, so
/// their number can't be worked out exactly from the file's size.
private func silentMP3(frames: Int) -> Data {
    var data = Data()
    for frame in 1 ... frames {
        let size = frame * 144 * 64000 / 44100 - (frame - 1) * 144 * 64000 / 44100
        data += [0xFF, 0xFB, size == 209 ? 0x52 : 0x50, 0x64]
        data += [UInt8](repeating: 0, count: size - 4)
    }
    return data
}

@Test func constantBitrateFilesOfAnyLengthPassTheCheck() throws {
    try inTempFolder { folder in
        for frames in 2000 ..< 2012 {
            let file = folder.appendingPathComponent("\(frames).mp3")
            try silentMP3(frames: frames).write(to: file)
            let half = frames * 1152 * 1000 / 44100 / 2
            let plan = try ChapterSplitter.plan(files: [file], chapters: [
                SplitChapter(title: "One", lengthMs: half),
                SplitChapter(title: "Two", lengthMs: half),
            ])
            #expect(plan.sources[0].packets.count == frames)
            #expect(throws: Never.self, "\(frames) frames") {
                let made = try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"))
                // The new files can be split again.
                let counts = try made.map { try SplitSource(url: $0).packets.count }
                #expect(counts.reduce(0, +) == frames)
            }
        }
    }
}

@Test func filesThatCannotBeSplitAreRefused() throws {
    let mono = try Book.files("mono"), stereo = try Book.files("stereo-vbr")
    #expect(throws: SplitError.mixedFormats) {
        try ChapterSplitter.plan(files: [mono[0], stereo[1]], chapters: Book.chapters)
    }
    let flac = Book.directory.deletingLastPathComponent().appendingPathComponent("sample.flac")
    #expect(throws: SplitError.unsupportedFormat("sample.flac")) {
        try ChapterSplitter.plan(files: [flac], chapters: Book.chapters)
    }
    // A missing file leaves the total too short.
    #expect(throws: SplitError.self) {
        try ChapterSplitter.plan(files: Array(mono.prefix(3)), chapters: Book.chapters)
    }
}

@Test func aFailureOrCancelLeavesNothingBehind() async throws {
    let plan = try ChapterSplitter.plan(files: Book.files("mono"), chapters: Book.chapters)
    try inTempFolder { folder in
        #expect(throws: CocoaError.self) {
            try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"),
                                      tag: { _, part in
                                          if part.id == 3 { throw CocoaError(.fileWriteUnknown) }
                                      })
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left.isEmpty)
    }
    try await Task {
        try inTempFolder { folder in
            #expect(throws: CancellationError.self) {
                try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"),
                                          tag: { _, part in
                                              if part.id == 2 {
                                                  withUnsafeCurrentTask { $0?.cancel() }
                                              }
                                          })
            }
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(left.isEmpty)
        }
    }.value
}

@Test func aFileChangedSinceThePreviewIsRefused() throws {
    try inTempFolder { folder in
        let copies = try Book.files("mono").map { file in
            let copy = folder.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        }
        let plan = try ChapterSplitter.plan(files: copies, chapters: Book.chapters)
        let handle = try FileHandle(forWritingTo: copies[2])
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0]))
        try handle.close()
        #expect(throws: SplitError.sourceChanged("Part 3.mp3")) {
            try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"))
        }
    }
}

@Test func anExistingFolderIsNeverUsed() throws {
    try inTempFolder { folder in
        let wanted = folder.appendingPathComponent("Book")
        try FileManager.default.createDirectory(at: wanted, withIntermediateDirectories: false)
        let plan = try ChapterSplitter.plan(files: Book.files("mono"), chapters: Book.chapters)
        let made = try ChapterSplitter.write(plan, to: wanted)
        #expect(made.first?.deletingLastPathComponent().lastPathComponent == "Book 2")
        let left = try FileManager.default.contentsOfDirectory(atPath: wanted.path)
        #expect(left.isEmpty)
    }
}

/// A crash or force quit can leave a hidden staging folder; the next split there removes it
/// once it is old enough that no split can still be writing it (#98).
@Test func aStagingFolderLeftByACrashIsRemoved() throws {
    try inTempFolder { folder in
        let fm = FileManager.default
        func staging(age: TimeInterval) throws -> URL {
            let url = folder.appendingPathComponent(".liner-split-\(UUID().uuidString)")
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            try Data([1]).write(to: url.appendingPathComponent("01 Part.mp3"))
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)],
                                 ofItemAtPath: url.path)
            return url
        }
        let old = try staging(age: 2 * 3600)
        let recent = try staging(age: 60)
        let other = folder.appendingPathComponent(".liner-split-mine")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)],
                             ofItemAtPath: other.path)
        let plan = try ChapterSplitter.plan(files: Book.files("mono"), chapters: Book.chapters)
        _ = try ChapterSplitter.write(plan, to: folder.appendingPathComponent("Out"))
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: recent.path))
        #expect(fm.fileExists(atPath: other.path))
    }
}

/// A packet that can't be read names its file, not "audio data" (#98).
@Test func aReadErrorNamesTheFile() throws {
    try inTempFolder { folder in
        let copy = folder.appendingPathComponent("Part 9.mp3")
        try FileManager.default.copyItem(at: Book.files("mono")[1], to: copy)
        let source = try SplitSource(url: copy)
        let file = try AudioFile(reading: copy)
        let handle = try FileHandle(forWritingTo: copy)
        try handle.truncate(atOffset: 2000)
        try handle.close()
        #expect(throws: SplitError.unreadable("Part 9.mp3")) {
            try file.read(source.packets) { _, _ in }
        }
    }
}
